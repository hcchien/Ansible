defmodule AnsibleRelay.StagedDrafts do
  @moduledoc """
  Cross-device verification handoff manager for V3 Phase 2.

  Allows a desktop user who hits a `min_post_tier` gate (`Lv.1` or `Lv.2`) to
  temporarily stage their public draft with explicit consent + short TTL (15m),
  scan a QR code on their phone to complete SMS OTP or Passport NFC, and have
  the draft automatically signed, published, and wiped from staging.
  """

  import Ecto.Query

  alias AnsibleRelay.{
    HostedCustody,
    IdentityCache,
    OpStore,
    Repo
  }

  alias AnsibleRelay.Db.{HostedAccount, StagedDraft}
  alias AnsibleRelay.ForumHost.{Moderation, PostingGate}
  alias AnsibleRelay.ReadModel.Projector

  @default_ttl_seconds 900
  @max_ttl_seconds 1_800

  @doc "Stages a short-lived public draft for cross-device verification handoff."
  def create(%HostedAccount{} = account, params) when is_map(params) do
    purge_expired()

    with :ok <- require_disclosure(params["staging_disclosed"]),
         {:ok, entity_type} <- validate_entity_type(params["entity_type"]),
         {:ok, payload} <- validate_payload(params["payload"]),
         {:ok, board_id} <- extract_board_id(params["board_id"] || payload["boardId"]),
         {:ok, required_tier} <- validate_tier(params["required_tier"]) do
      ttl =
        case params["ttl_seconds"] do
          n when is_integer(n) and n >= 60 -> min(n, @max_ttl_seconds)
          _ -> @default_ttl_seconds
        end

      handoff_id = "dh_" <> (:crypto.strong_rand_bytes(16) |> Base.url_encode64(padding: false))
      expires_at = DateTime.add(DateTime.utc_now(), ttl, :second)

      attrs = %{
        handoff_id: handoff_id,
        account_id: account.id,
        did: account.did,
        board_id: board_id,
        entity_type: entity_type,
        payload: Map.put_new(payload, "boardId", board_id),
        required_tier: required_tier,
        status: "pending_verification",
        expires_at: expires_at
      }

      case %StagedDraft{} |> StagedDraft.changeset(attrs) |> Repo.insert() do
        {:ok, draft} -> {:ok, draft}
        {:error, _} -> {:error, :draft_staging_failed}
      end
    end
  end

  @doc "Fetches a staged draft owned by `account`, expiring and wiping it if past TTL."
  def get_for_account(%HostedAccount{} = account, handoff_id) when is_binary(handoff_id) do
    case Repo.get(StagedDraft, handoff_id) do
      nil ->
        {:error, :not_found}

      %StagedDraft{account_id: aid} when aid != account.id ->
        {:error, :forbidden}

      %StagedDraft{} = draft ->
        if draft.status == "pending_verification" and
             DateTime.compare(DateTime.utc_now(), draft.expires_at) != :lt do
          {:ok, expired} =
            draft
            |> StagedDraft.changeset(%{status: "expired", payload: %{}})
            |> Repo.update()

          {:ok, expired}
        else
          {:ok, draft}
        end
    end
  end

  @doc "Cancels and immediately wipes a staged draft."
  def cancel(%HostedAccount{} = account, handoff_id) when is_binary(handoff_id) do
    with {:ok, draft} <- get_for_account(account, handoff_id) do
      Repo.delete(draft)
      :ok
    end
  end

  @doc """
  Auto-publishes a pending staged draft once `account` satisfies the board's
  `min_post_tier`, then immediately wipes the staged payload.
  """
  def publish_for_account(conn, %HostedAccount{} = account, handoff_id)
      when is_binary(handoff_id) do
    with {:ok, draft} <- get_for_account(account, handoff_id),
         :ok <- ensure_pending(draft),
         :ok <- check_board_gate(conn, draft.board_id, account.did),
         :ok <- check_thread_lock(draft.entity_type, draft.payload),
         op_id <- "op_" <> (:crypto.strong_rand_bytes(12) |> Base.encode16(case: :lower)),
         entity_id <- "e_" <> (:crypto.strong_rand_bytes(12) |> Base.encode16(case: :lower)),
         payload_json <- Jason.encode!(draft.payload),
         unsigned <- %{
           "op_id" => op_id,
           "author_did" => account.did,
           "entity_type" => draft.entity_type,
           "entity_id" => entity_id,
           "op_type" => "insert",
           "payload" => payload_json
         },
         {:ok, signature} <- HostedCustody.sign_op(account, unsigned),
         true <-
           IdentityCache.verify_signature(
             account.did,
             HostedCustody.canonical_op_signing_payload(unsigned),
             signature
           ),
         op <- %{
           op_id: op_id,
           author_did: account.did,
           entity_type: draft.entity_type,
           entity_id: entity_id,
           op_type: "insert",
           payload: payload_json,
           signature: signature,
           schema_version: AnsibleRelay.Protocol.current_version(),
           received_at: DateTime.utc_now() |> DateTime.to_iso8601()
         },
         {:ok, log_id} <- OpStore.append(op) do
      Projector.project_op(op, log_id)
      AnsibleRelay.Push.WakeScheduler.op_accepted(op)

      # Wipe staged draft payload immediately upon publication (Base Rule 2).
      draft
      |> StagedDraft.changeset(%{
        status: "published",
        published_op_id: op_id,
        payload: %{}
      })
      |> Repo.update()

      {:ok, %{op_id: op_id, log_id: log_id, entity_id: entity_id, entity_type: draft.entity_type}}
    else
      false -> {:error, :hosted_signing_verification_failed}
      error -> error
    end
  end

  @doc "Deletes expired staged drafts whose TTL has passed."
  def purge_expired do
    now = DateTime.utc_now()

    from(d in StagedDraft,
      where: d.expires_at < ^now and d.status == "pending_verification"
    )
    |> Repo.delete_all()

    :ok
  end

  @doc "Builds a QR handoff payload URI for the mobile app."
  def qr_payload(%StagedDraft{} = draft) do
    "elix://verify-handoff?" <>
      URI.encode_query(%{
        handoff_id: draft.handoff_id,
        tier: draft.required_tier
      })
  end

  defp require_disclosure(true), do: :ok
  defp require_disclosure(_), do: {:error, :staging_disclosure_required}

  defp validate_entity_type(t) when t in ~w(thread post), do: {:ok, t}
  defp validate_entity_type(_), do: {:error, :invalid_entity_type}

  defp validate_payload(%{"visibility" => "private"}), do: {:error, :private_content}
  defp validate_payload(map) when is_map(map) and map_size(map) > 0, do: {:ok, map}
  defp validate_payload(_), do: {:error, :invalid_payload}

  defp extract_board_id(id) when is_binary(id) and byte_size(id) > 0, do: {:ok, id}
  defp extract_board_id(_), do: {:error, :board_id_required}

  defp validate_tier(t) when t in [1, 2], do: {:ok, t}
  defp validate_tier(_), do: {:error, :invalid_required_tier}

  defp ensure_pending(%StagedDraft{status: "pending_verification"}), do: :ok
  defp ensure_pending(%StagedDraft{status: "expired"}), do: {:error, :draft_expired}
  defp ensure_pending(%StagedDraft{status: "published"}), do: {:error, :draft_already_published}
  defp ensure_pending(_), do: {:error, :draft_not_pending}

  defp check_board_gate(conn, board_id, author_did) do
    case PostingGate.get_board(board_id) do
      nil -> :ok
      board -> PostingGate.authorize_board_post(conn, board, author_did)
    end
  end

  defp check_thread_lock("post", payload) do
    Moderation.authorize_thread_post(payload["threadId"] || payload["thread_id"])
  end

  defp check_thread_lock(_, _), do: :ok
end
