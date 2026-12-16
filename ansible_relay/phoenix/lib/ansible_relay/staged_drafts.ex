defmodule AnsibleRelay.StagedDrafts do
  @moduledoc """
  Cross-device verification handoff manager for V3 Phase 2.

  Allows a desktop user who hits a `min_post_tier` gate (`Lv.1` or `Lv.2`) to
  temporarily stage their public draft with explicit consent + short TTL (15m),
  scan a QR code on their phone to complete SMS OTP or Passport NFC, and have
  the draft automatically signed, published, and wiped from staging.
  """

  import Ecto.Query

  alias AnsibleRelay.{HostedContentStore, Repo}
  alias AnsibleRelay.Db.{HostedAccount, StagedDraft}

  @default_ttl_seconds 900
  @max_ttl_seconds 1_800

  @doc "Stages a short-lived public draft for cross-device verification handoff."
  def create(%HostedAccount{} = account, params) when is_map(params) do
    purge_expired()

    with :ok <- require_disclosure(params["staging_disclosed"]),
         {:ok, entity_type} <- validate_entity_type(params["entity_type"]),
         {:ok, payload} <- validate_payload(params["payload"]),
         {:ok, board_id} <- extract_board_id(params["board_id"] || payload["boardId"]),
         {:ok, required_tier} <- validate_tier(params["required_tier"]),
         :ok <- public_target(board_id, payload) do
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
        payload: Map.put(payload, "boardId", board_id),
        required_tier: required_tier,
        status: "pending_verification",
        expires_at: expires_at
      }

      case %StagedDraft{} |> StagedDraft.changeset(attrs) |> Repo.insert(log: false) do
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
          from(d in StagedDraft,
            where: d.handoff_id == ^handoff_id and d.status == "pending_verification"
          )
          |> Repo.update_all(set: [status: "expired", payload: %{}])

          case Repo.get(StagedDraft, handoff_id) do
            nil -> {:error, :not_found}
            latest -> {:ok, latest}
          end
        else
          {:ok, draft}
        end
    end
  end

  @doc "Cancels and immediately wipes a staged draft."
  def cancel(%HostedAccount{} = account, handoff_id) when is_binary(handoff_id) do
    result =
      Repo.transaction(fn ->
        draft =
          Repo.one(from(d in StagedDraft, where: d.handoff_id == ^handoff_id, lock: "FOR UPDATE"))

        case draft do
          nil -> Repo.rollback(:not_found)
          %{account_id: id} when id != account.id -> Repo.rollback(:forbidden)
          %{status: "published"} -> Repo.rollback(:draft_already_published)
          _ -> Repo.delete!(draft)
        end
      end)

    case result do
      {:ok, _} -> :ok
      error -> error
    end
  end

  @doc """
  Auto-publishes a pending staged draft once `account` satisfies the board's
  `min_post_tier`, then immediately wipes the staged payload.
  """
  def publish_for_account(conn, %HostedAccount{} = account, handoff_id)
      when is_binary(handoff_id) do
    result =
      Repo.transaction(fn ->
        # Serializes publication/cancellation; content and payload wiping commit together.
        draft =
          Repo.one(from(d in StagedDraft, where: d.handoff_id == ^handoff_id, lock: "FOR UPDATE"))

        with %StagedDraft{account_id: aid} when aid == account.id <- draft,
             :ok <- ensure_pending(draft),
             true <- DateTime.compare(DateTime.utc_now(), draft.expires_at) == :lt,
             :ok <- public_target(draft.board_id, draft.payload),
             :ok <- current_tier(account, draft.required_tier),
             {:ok, row} <-
               HostedContentStore.write(conn, account, %{
                 "entity_type" => draft.entity_type,
                 "entity_id" => "draft_" <> draft.handoff_id,
                 "action" => "insert",
                 "payload" => draft.payload
               }) do
          draft
          |> StagedDraft.changeset(%{
            status: "published",
            published_op_id: row.publication_id,
            payload: %{}
          })
          |> Repo.update!()

          row
        else
          nil -> Repo.rollback(:not_found)
          %StagedDraft{} -> Repo.rollback(:forbidden)
          false -> Repo.rollback(:draft_expired)
          {:error, reason} -> Repo.rollback(reason)
          {:error, a, b, c} -> Repo.rollback({a, b, c})
          {:error, a, b} -> Repo.rollback({a, b})
        end
      end)

    case result do
      {:ok, row} ->
        AnsibleRelay.Push.WakeScheduler.publication_accepted(row, "insert")
        # published_op_id remains a wire/database alias for older handoff clients.
        {:ok,
         Map.merge(HostedContentStore.receipt(row), %{
           op_id: row.publication_id,
           log_id: row.sequence
         })}

      error ->
        error
    end
  end

  @doc "Deletes expired staged drafts whose TTL has passed."
  def purge_expired do
    now = DateTime.utc_now()

    from(d in StagedDraft,
      where: d.expires_at < ^now and d.status in ["pending_verification", "expired"]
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

  defp current_tier(account, tier) do
    current = Repo.one!(from(a in HostedAccount, where: a.id == ^account.id, lock: "FOR SHARE"))

    if AnsibleRelay.HostedQualifications.effective(current).trust_tier >= tier,
      do: :ok,
      else: {:error, :tier_required}
  end

  defp public_target(id, payload) do
    if Map.get(payload, "boardId", id) == id and Map.get(payload, "board_id", id) == id and
         not is_nil(AnsibleRelay.PublicBoardAccess.board(id, [id])),
       do: :ok,
       else: {:error, :private_content}
  end

  defp validate_payload(%{"visibility" => v}) when v != "public", do: {:error, :private_content}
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
end

defmodule AnsibleRelay.StagedDrafts.Sweeper do
  use GenServer
  def start_link(enabled: false), do: :ignore
  def start_link(_), do: GenServer.start_link(__MODULE__, nil)

  def init(_) do
    send(self(), :purge)
    {:ok, nil}
  end

  def handle_info(:purge, state) do
    AnsibleRelay.StagedDrafts.purge_expired()
    Process.send_after(self(), :purge, 30_000)
    {:noreply, state}
  end
end
