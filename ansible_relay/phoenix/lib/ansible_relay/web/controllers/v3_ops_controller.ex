defmodule AnsibleRelay.Web.Controllers.V3OpsController do
  @moduledoc """
  V3 Thin-Client JSON Write API (Server-signed `did:elix` over authenticated
  `hosted_custody` sessions).

  Thin Clients (Web & Native App) send plain JSON operations without running
  Drift/SQLite Delta Sync or client-side Rust FFI signing. Relay verifies the
  active session, enforces board `min_post_tier`, thread locks, rate limits,
  and fail-closed private-content guards, signs the canonical Op with the
  account's `hosted_custody` `did:elix` Ed25519 key, and appends to `OpStore`
  so AppView indexes and verifies it natively.
  """

  import Plug.Conn

  alias AnsibleRelay.{
    AbuseDetector,
    ClientIntegrity,
    HostedCustody,
    IdentityCache,
    OpStore,
    ReputationTier
  }

  alias AnsibleRelay.ForumHost.{Moderation, PostingGate, Store}
  alias AnsibleRelay.Web.Plugs.VerifyHostedSession

  @valid_entity_types ~w(board thread post reaction murmur note follow profile comment context_note)
  @valid_op_types ~w(insert update delete)
  @gated_entity_types ~w(thread post)
  @content_entity_types ~w(murmur note context_note)

  # POST /api/v3/ops
  def create_op(conn, params) do
    conn = VerifyHostedSession.call(conn, ["forum:post"])

    if conn.halted do
      conn
    else
      do_create_op(conn, params)
    end
  end

  # POST /api/v3/boards
  def create_board(conn, params) do
    conn = VerifyHostedSession.call(conn, ["board:create"])

    if conn.halted do
      conn
    else
      do_create_board(conn, params)
    end
  end

  defp do_create_op(conn, params) do
    account = conn.assigns.hosted_account
    author_did = account.did

    with {:ok, entity_type} <- validate_enum(params["entity_type"], @valid_entity_types, "entity_type"),
         {:ok, op_type} <- validate_enum(params["op_type"], @valid_op_types, "op_type"),
         {:ok, entity_id} <- normalize_entity_id(params["entity_id"]),
         {:ok, payload_json, payload_map} <- normalize_payload(params["payload"]),
         :ok <- reject_private_content(entity_type, payload_map),
         :ok <- check_abuse_limit(author_did),
         :ok <- check_original_author(entity_type, entity_id, op_type, author_did),
         :ok <- check_posting_gate(conn, entity_type, op_type, payload_map, author_did),
         :ok <- check_thread_lock(entity_type, op_type, payload_map),
         op_id <- normalize_op_id(params["op_id"]),
         unsigned <- %{
           "op_id" => op_id,
           "author_did" => author_did,
           "entity_type" => entity_type,
           "entity_id" => entity_id,
           "op_type" => op_type,
           "payload" => payload_json
         },
         {:ok, signature} <- HostedCustody.sign_op(account, unsigned),
         :ok <- verify_own_signature(author_did, unsigned, signature),
         op <- %{
           op_id: op_id,
           author_did: author_did,
           entity_type: entity_type,
           entity_id: entity_id,
           op_type: op_type,
           payload: payload_json,
           signature: signature,
           schema_version: AnsibleRelay.Protocol.current_version(),
           received_at: DateTime.utc_now() |> DateTime.to_iso8601()
         },
         {:ok, log_id} <- persist_op(op, entity_type, op_type, payload_map) do
      AnsibleRelay.Metrics.inc("relay_op_ingest_total", %{
        entity_type: op.entity_type,
        op_type: op.op_type
      })

      AnsibleRelay.Metrics.inc("relay_hosted_ops_total", %{
        entity_type: op.entity_type,
        op_type: op.op_type
      })

      AnsibleRelay.ReadModel.Projector.project_op(op, log_id)
      AnsibleRelay.Push.WakeScheduler.op_accepted(op)

      send_json(conn, 202, %{
        accepted: true,
        op_id: op_id,
        log_id: log_id,
        author_did: author_did,
        entity_type: entity_type,
        entity_id: entity_id,
        custody_class: account.custody_class
      })
    else
      {:error, :invalid_enum, field, valid} ->
        send_json(conn, 422, %{error: "invalid_value", field: field, valid: valid})

      {:error, :invalid_payload} ->
        send_json(conn, 422, %{error: "invalid_op_payload"})

      {:error, :private_content} ->
        send_json(conn, 422, %{error: "private_content_not_relayable"})

      {:error, :rate_limited, detail} ->
        send_json(conn, 429, %{error: "rate_limited", detail: detail})

      {:error, :posting_requires_tier, required_tier, current_tier} ->
        send_json(conn, 403, %{
          error: "posting_requires_tier",
          required_tier: required_tier,
          required_trust_tier: ReputationTier.to_trust_tier(required_tier),
          current_tier: current_tier,
          current_trust_tier: ReputationTier.to_trust_tier(current_tier)
        })

      {:error, :thread_locked, reason_code} ->
        send_json(conn, 403, %{error: "thread_locked", reason_code: reason_code})

      {:error, :not_original_author} ->
        send_json(conn, 403, %{error: "not_original_author"})

      {:error, :original_content_not_found} ->
        send_json(conn, 404, %{error: "original_content_not_found"})

      {:error, :duplicate} ->
        send_json(conn, 409, %{error: "duplicate_op_id"})

      {:error, :active_reaction_exists} ->
        send_json(conn, 409, %{error: "active_reaction_exists"})

      {:error, :self_custody_required} ->
        send_json(conn, 403, %{
          error: "self_custody_required",
          detail: "Account has migrated to self-custody; sign ops client-side via /api/v1/ops."
        })

      {:error, reason} ->
        send_json(conn, 422, %{error: to_string(reason)})
    end
  end

  defp do_create_board(conn, params) do
    account = conn.assigns.hosted_account
    min_post_tier = normalize_min_post_tier(params["min_post_tier"])

    with {:ok, _integrity} <-
           ClientIntegrity.verify(
             params["client_integrity"],
             "create_board",
             %{remote_ip: remote_ip(conn)}
           ),
         :ok <- validate_min_post_tier(min_post_tier),
         posting_policy <- Map.put(params["posting_policy"] || %{}, "min_post_tier", min_post_tier),
         attrs <- %{
           intent_id: params["intent_id"] || ("v3_board_" <> random_hex(12)),
           author_did: account.did,
           title: params["title"],
           description: params["description"] || "",
           tags: params["tags"] || [],
           posting_policy: posting_policy
         },
         {:ok, board} <- Store.create_board(attrs) do
      send_json(conn, 201, %{
        board: board,
        min_post_tier: min_post_tier,
        min_trust_tier: ReputationTier.to_trust_tier(min_post_tier),
        author_did: account.did,
        custody_class: account.custody_class
      })
    else
      {:error, status, payload} when is_integer(status) and is_map(payload) ->
        send_json(conn, status, payload)

      {:error, :invalid_min_post_tier} ->
        send_json(conn, 422, %{
          error: "invalid_min_post_tier",
          valid: [0, 1, 2] ++ ReputationTier.allowed_min_post_tiers()
        })

      {:error, {:invalid_board, missing}} ->
        send_json(conn, 422, %{error: "invalid_board", missing_fields: missing})

      {:error, reason} ->
        send_json(conn, 422, %{error: to_string(reason)})
    end
  end

  defp persist_op(op, "reaction", "insert", %{"targetType" => tt, "targetId" => tid})
       when tt in ["thread", "post"] and is_binary(tid) and tid != "" do
    OpStore.append_reaction_insert(op, tt, tid)
  end

  defp persist_op(op, entity_type, op_type, _payload_map)
       when op_type in ["update", "delete"] and
              entity_type in ["thread", "post", "comment", "reaction", "context_note"] do
    OpStore.append_author_mutation(op)
  end

  defp persist_op(op, _entity_type, _op_type, _payload_map) do
    OpStore.append(op)
  end

  defp verify_own_signature(author_did, unsigned, signature) do
    message = HostedCustody.canonical_op_signing_payload(unsigned)

    if IdentityCache.verify_signature(author_did, message, signature) do
      :ok
    else
      {:error, :hosted_signing_verification_failed}
    end
  end

  # Constitution V2.0 Base Rule 2: private content must fail closed and never
  # enter the public Relay op log.
  defp reject_private_content(entity_type, payload_map) when entity_type in @content_entity_types do
    if Map.get(payload_map, "visibility") == "private" do
      {:error, :private_content}
    else
      :ok
    end
  end

  defp reject_private_content(_entity_type, payload_map) do
    if Map.get(payload_map, "visibility") == "private" do
      {:error, :private_content}
    else
      :ok
    end
  end

  defp check_abuse_limit(author_did) do
    case AbuseDetector.check_did(author_did) do
      :ok ->
        :ok

      {:error, :rate_limited, detail} ->
        AnsibleRelay.Metrics.inc("relay_abuse_rejections_total", %{subject_type: "did"})
        {:error, :rate_limited, detail}
    end
  end

  defp check_original_author(_entity_type, _entity_id, "insert", _author_did), do: :ok

  defp check_original_author(entity_type, entity_id, op_type, author_did)
       when op_type in ["update", "delete"] and
              entity_type in ["thread", "post", "comment", "reaction", "context_note"] do
    case OpStore.create_op_author(entity_type, entity_id) do
      ^author_did -> :ok
      nil -> {:error, :original_content_not_found}
      _ -> {:error, :not_original_author}
    end
  end

  defp check_original_author(_, _, _, _), do: :ok

  defp check_posting_gate(conn, entity_type, "insert", payload_map, author_did)
       when entity_type in @gated_entity_types do
    board_id = payload_map["boardId"] || payload_map["board_id"]

    if is_binary(board_id) and board_id != "" do
      case PostingGate.get_board(board_id) do
        nil ->
          :ok

        board ->
          if entity_type == "thread" and is_map(payload_map["poll"]) do
            PostingGate.authorize_poll_creation(conn, board, author_did)
          else
            PostingGate.authorize_board_post(conn, board, author_did)
          end
      end
    else
      :ok
    end
  end

  defp check_posting_gate(_conn, _entity_type, _op_type, _payload_map, _author_did), do: :ok

  defp check_thread_lock("post", "insert", payload_map) do
    thread_id = payload_map["threadId"] || payload_map["thread_id"]
    Moderation.authorize_thread_post(thread_id)
  end

  defp check_thread_lock(_entity_type, _op_type, _payload_map), do: :ok

  defp validate_enum(value, valid, field) do
    if value in valid, do: {:ok, value}, else: {:error, :invalid_enum, field, valid}
  end

  defp normalize_entity_id(id) when is_binary(id) and byte_size(id) > 0, do: {:ok, id}
  defp normalize_entity_id(nil), do: {:ok, "e_" <> random_hex(12)}
  defp normalize_entity_id(_), do: {:error, :invalid_entity_id}

  defp normalize_op_id(id) when is_binary(id) and byte_size(id) > 0, do: id
  defp normalize_op_id(_), do: "op_" <> random_hex(12)

  defp normalize_payload(payload) when is_map(payload) do
    {:ok, Jason.encode!(payload), payload}
  end

  defp normalize_payload(payload) when is_binary(payload) and byte_size(payload) > 0 do
    case Jason.decode(payload) do
      {:ok, map} when is_map(map) -> {:ok, payload, map}
      _ -> {:error, :invalid_payload}
    end
  end

  defp normalize_payload(_), do: {:error, :invalid_payload}

  defp normalize_min_post_tier(nil), do: "sms_verified"
  defp normalize_min_post_tier(tier) when tier in [0, 1, 2], do: ReputationTier.from_trust_tier(tier)
  defp normalize_min_post_tier(tier) when is_binary(tier), do: tier
  defp normalize_min_post_tier(_), do: :invalid

  defp validate_min_post_tier(:invalid), do: {:error, :invalid_min_post_tier}

  defp validate_min_post_tier(tier) do
    if ReputationTier.valid_min_post_tier?(tier), do: :ok, else: {:error, :invalid_min_post_tier}
  end

  defp remote_ip(conn) do
    case get_req_header(conn, "x-forwarded-for") do
      [forwarded | _] -> forwarded |> String.split(",") |> List.first() |> String.trim()
      _ -> conn.remote_ip |> :inet.ntoa() |> to_string()
    end
  end

  defp random_hex(bytes) do
    bytes |> :crypto.strong_rand_bytes() |> Base.encode16(case: :lower)
  end

  defp send_json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(body))
  end
end
