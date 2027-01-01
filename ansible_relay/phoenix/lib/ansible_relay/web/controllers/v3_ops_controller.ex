defmodule AnsibleRelay.Web.Controllers.V3OpsController do
  @moduledoc "V3 direct content CRUD. The old /ops URL is an adapter, never an Op write."
  import Plug.Conn

  alias AnsibleRelay.{
    ClientIntegrity,
    HostedCustody,
    HostedQualifications,
    HostedContentStore,
    ReputationTier
  }

  alias AnsibleRelay.ForumHost.Store
  alias AnsibleRelay.Web.Plugs.VerifyHostedSession
  alias AnsibleRelay.ContentIdempotency

  def create_op(conn, params) do
    if idempotency_fields?(conn, params) do
      send_json(conn, 422, %{error: "idempotency_not_supported"})
    else
      mutate(conn, Map.put(params, "action", params["op_type"]), true)
    end
  end

  def create_content(conn, params) do
    # No Idempotency-Key: unchanged legacy path.
    if get_req_header(conn, "idempotency-key") == [] do
      mutate(conn, Map.put(params, "action", "insert"))
    else
      keyed_create_content(conn, params)
    end
  end

  defp keyed_create_content(conn, params) do
    # Session and scope are checked before reporting key format errors.
    authed = VerifyHostedSession.call(conn, ["forum:post"])

    if authed.halted do
      authed
    else
      keyed_create_content_after_auth(conn, params)
    end
  end

  defp keyed_create_content_after_auth(conn, params) do
    case ContentIdempotency.fetch_key(conn) do
      :none -> mutate(conn, Map.put(params, "action", "insert"))
      {:ok, key} -> create_content_idempotent(conn, Map.put(params, "action", "insert"), key)
      {:error, reason} -> send_json(conn, 422, %{error: to_string(reason)})
    end
  end

  def update_content(conn, params), do: mutate_without_idempotency(conn, params, "update")
  def delete_content(conn, params), do: mutate_without_idempotency(conn, params, "delete")

  defp mutate_without_idempotency(conn, params, action) do
    if idempotency_fields?(conn, params) do
      send_json(conn, 422, %{error: "idempotency_not_supported"})
    else
      mutate(conn, Map.put(params, "action", action))
    end
  end

  defp idempotency_fields?(conn, params) do
    get_req_header(conn, "idempotency-key") != [] or Map.has_key?(params, "draft_id") or
      Map.has_key?(params, "draft_revision")
  end

  # POST /api/v3/content with Idempotency-Key. Order: session + scope ->
  # cookie Origin (when an Origin header is sent) -> expected_author_did ->
  # key lookup/replay inside HostedContentStore.write/4.
  defp create_content_idempotent(conn, params, key) do
    conn = VerifyHostedSession.call(conn, ["forum:post"])

    cond do
      conn.halted ->
        conn

      cookie_origin_rejected?(conn) ->
        send_json(conn, 403, %{error: "invalid_origin"})

      not Map.has_key?(params, "expected_author_did") ->
        send_json(conn, 422, %{error: "expected_author_did_required"})

      params["expected_author_did"] != conn.assigns.hosted_account.did ->
        send_json(conn, 409, %{error: "account_changed"})

      true ->
        account = conn.assigns.hosted_account

        idempotency = %{
          key: key,
          status: 201,
          body: fn row -> HostedContentStore.receipt(row) end
        }

        case HostedContentStore.write(conn, account, params, idempotency) do
          {:ok, {:idempotency_replay, status, {:raw_json, raw}}} ->
            # Stored as the exact JSON text of the original response.
            conn
            |> put_resp_header("idempotency-replayed", "true")
            |> put_resp_content_type("application/json")
            |> send_resp(status, raw)

          {:ok, {:idempotency_replay, status, body}} ->
            conn
            |> put_resp_header("idempotency-replayed", "true")
            |> send_json(status, body)

          {:ok, row} ->
            # Only a newly committed publication schedules pushes/notifications.
            AnsibleRelay.Push.WakeScheduler.publication_accepted(row, "insert")
            send_json(conn, 201, HostedContentStore.receipt(row))

          {:error, :idempotency_in_progress} ->
            conn
            |> put_resp_header("retry-after", "1")
            |> send_json(409, %{error: "idempotency_in_progress"})

          {:error, :idempotency_key_reused} ->
            send_json(conn, 422, %{error: "idempotency_key_reused"})

          error ->
            write_error(conn, account, error)
        end
    end
  end

  # Cookie-authenticated keyed writes: a browser always sends Origin on POST,
  # so a present Origin must be allowlisted. Requests without Origin (native
  # clients, same-origin proxy hops that drop it) rely on SameSite=Lax.
  defp cookie_origin_rejected?(conn) do
    bearer? = match?(["Bearer " <> _], get_req_header(conn, "authorization"))

    case get_req_header(conn, "origin") do
      _ when bearer? ->
        false

      [] ->
        false

      [origin] ->
        origin not in Application.get_env(:ansible_relay, :web_allowed_origins, [
          "http://localhost:5173",
          "http://127.0.0.1:5173"
        ])

      _ ->
        true
    end
  end

  # GET /api/v3/content/submissions/:idempotency_key. The header-only form
  # supports every valid key, including keys containing "/" or "." / "..".
  def show_submission(conn, path_key) do
    conn = put_resp_header(conn, "cache-control", "private, no-store")
    conn = VerifyHostedSession.call(conn, ["forum:post"])

    cond do
      conn.halted ->
        conn

      cookie_origin_rejected?(conn) ->
        send_json(conn, 403, %{error: "invalid_origin"})

      true ->
        account = conn.assigns.hosted_account
        conn = fetch_query_params(conn)
        query = conn.query_params

        with :ok <- AnsibleRelay.AbuseDetector.check_submission_lookup(account.id),
             :ok <- check_lookup_account(query, account),
             {:ok, key} <- lookup_key(conn, path_key) do
          {status, body} = ContentIdempotency.submission(account, key)

          conn =
            if body["status"] == "in_progress",
              do: put_resp_header(conn, "retry-after", "1"),
              else: conn

          send_json(conn, status, body)
        else
          {:error, :rate_limited, seconds} ->
            conn
            |> put_resp_header("retry-after", Integer.to_string(seconds))
            |> send_json(429, %{error: "rate_limited"})

          {:error, :account_changed} ->
            send_json(conn, 409, %{error: "account_changed"})

          {:error, :invalid_idempotency_key} ->
            send_json(conn, 422, %{error: "invalid_idempotency_key"})
        end
    end
  end

  defp check_lookup_account(query, account) do
    if Map.has_key?(query, "expected_author_did") and
         query["expected_author_did"] != account.did,
       do: {:error, :account_changed},
       else: :ok
  end

  defp lookup_key(conn, nil) do
    case ContentIdempotency.fetch_key(conn) do
      {:ok, key} -> {:ok, key}
      _ -> {:error, :invalid_idempotency_key}
    end
  end

  defp lookup_key(conn, key) do
    with true <- ContentIdempotency.valid_key?(key),
         header when header == :none or header == {:ok, key} <-
           ContentIdempotency.fetch_key(conn) do
      {:ok, key}
    else
      _ -> {:error, :invalid_idempotency_key}
    end
  end

  def show_content(conn, params) do
    case AnsibleRelay.ReadModel.Queries.content(params["entity_type"], params["entity_id"]) do
      nil -> send_json(conn, 404, %{error: "content_not_found"})
      item -> send_json(conn, 200, %{content: item})
    end
  end

  defp mutate(conn, params, legacy \\ false) do
    conn = VerifyHostedSession.call(conn, ["forum:post"])

    cond do
      conn.halted ->
        conn

      Map.has_key?(params, "expected_author_did") and
          params["expected_author_did"] != conn.assigns.hosted_account.did ->
        send_json(conn, 409, %{error: "account_changed"})

      true ->
        account = conn.assigns.hosted_account

        case HostedContentStore.write(conn, account, params) do
          {:ok, row} ->
            AnsibleRelay.Push.WakeScheduler.publication_accepted(row, params["action"])
            body = HostedContentStore.receipt(row)

            body =
              if legacy,
                do: Map.merge(body, %{op_id: row.publication_id, log_id: row.sequence}),
                else: body

            status =
              if legacy, do: 202, else: if(params["action"] == "insert", do: 201, else: 200)

            send_json(conn, status, body)

          error ->
            write_error(conn, account, error)
        end
    end
  end

  def create_board(conn, params) do
    conn = VerifyHostedSession.call(conn, ["board:create"])
    if conn.halted, do: conn, else: do_create_board(conn, params)
  end

  defp write_error(conn, account, error) do
    case error do
      {:error, :invalid_enum, field, valid} ->
        send_json(conn, 422, %{error: "invalid_value", field: field, valid: valid})

      {:error, :invalid_payload} ->
        send_json(conn, 422, %{error: "invalid_content_payload"})

      {:error, :private_content} ->
        send_json(conn, 422, %{error: "private_content_not_relayable"})

      {:error, :rate_limited, detail} ->
        conn
        |> put_retry_after(detail)
        |> send_json(429, %{error: "rate_limited", detail: detail})

      {:error, :posting_requires_tier, required_tier, current_tier} ->
        send_json(
          conn,
          403,
          Map.merge(
            %{
              error: "posting_requires_tier",
              required_tier: required_tier,
              required_trust_tier: ReputationTier.to_trust_tier(required_tier),
              current_tier: current_tier,
              current_trust_tier: ReputationTier.to_trust_tier(current_tier)
            },
            HostedQualifications.failure_details(account)
          )
        )

      {:error, :posting_requires_attributes, required_attrs, missing_attrs} ->
        send_json(
          conn,
          403,
          Map.merge(
            %{
              error: "posting_requires_attributes",
              required_attributes: required_attrs,
              missing_attributes: missing_attrs,
              required_trust_tier: 2,
              current_trust_tier: account.trust_tier
            },
            HostedQualifications.failure_details(account)
          )
        )

      {:error, :thread_locked, reason_code} ->
        send_json(conn, 403, %{error: "thread_locked", reason_code: reason_code})

      {:error, :not_original_author} ->
        send_json(conn, 403, %{error: "not_original_author"})

      {:error, :original_content_not_found} ->
        send_json(conn, 404, %{error: "original_content_not_found"})

      {:error, reason} when reason in [:entity_exists, :revision_conflict, :content_deleted] ->
        send_json(conn, 409, %{error: to_string(reason)})

      {:error, :active_reaction_exists} ->
        send_json(conn, 409, %{error: "active_reaction_exists"})

      {:error, :self_custody_required} ->
        send_json(conn, 403, %{
          error: "self_custody_required",
          detail: "Account has migrated to self-custody; sign ops client-side via /api/v1/ops."
        })

      {:error, %Ecto.Changeset{}} ->
        send_json(conn, 422, %{error: "invalid_content"})

      {:error, reason} ->
        send_json(conn, 422, %{error: to_string(reason)})
    end
  end

  defp do_create_board(conn, params) do
    account = conn.assigns.hosted_account
    min_post_tier = normalize_min_post_tier(params["min_post_tier"])

    required_attrs =
      HostedCustody.normalize_verified_attributes(
        params["required_attributes"] || get_in(params, ["posting_policy", "required_attributes"]) ||
          []
      )

    # Attribute-gated boards (e.g. twn_citizen, age_18_plus) require Lv.2 Passport NFC.
    effective_min_post_tier =
      if required_attrs != [] and ReputationTier.to_trust_tier(min_post_tier) < 2 do
        "verified_human"
      else
        min_post_tier
      end

    with {:ok, _integrity} <-
           ClientIntegrity.verify(
             params["client_integrity"],
             "create_board",
             %{remote_ip: remote_ip(conn)}
           ),
         :ok <- check_board_creation_qualification(account.did),
         :ok <- validate_min_post_tier(effective_min_post_tier),
         posting_policy <-
           (params["posting_policy"] || %{})
           |> Map.put("min_post_tier", effective_min_post_tier)
           |> maybe_put_required_attributes(required_attrs),
         attrs <- %{
           intent_id: params["intent_id"] || "v3_board_" <> random_hex(12),
           author_did: account.did,
           title: params["title"],
           description: params["description"] || "",
           tags: params["tags"] || [],
           posting_policy: posting_policy
         },
         {:ok, board} <- Store.create_board(attrs) do
      send_json(conn, 201, %{
        board: board,
        min_post_tier: effective_min_post_tier,
        min_trust_tier: ReputationTier.to_trust_tier(effective_min_post_tier),
        required_attributes: required_attrs,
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

  defp check_board_creation_qualification(did) do
    account = HostedQualifications.current(did)

    if account && account.trust_tier == 2 do
      :ok
    else
      {:error, 403,
       Map.merge(
         %{
           error: "board_creation_requires_tier",
           required_trust_tier: 2,
           current_trust_tier: if(account, do: account.trust_tier, else: 0)
         },
         if(account, do: HostedQualifications.failure_details(account), else: %{})
       )}
    end
  end

  defp maybe_put_required_attributes(policy, []), do: policy

  defp maybe_put_required_attributes(policy, attrs),
    do: Map.put(policy, "required_attributes", attrs)

  defp normalize_min_post_tier(nil), do: "sms_verified"

  defp normalize_min_post_tier(tier) when tier in [0, 1, 2],
    do: ReputationTier.from_trust_tier(tier)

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

  # Adds the standard Retry-After header (whole seconds, rounded up, min 1)
  # without changing the JSON body, so existing clients are unaffected.
  defp put_retry_after(conn, detail) when is_map(detail) do
    case Map.get(detail, :retry_after_ms) || Map.get(detail, "retry_after_ms") do
      ms when is_integer(ms) and ms >= 0 ->
        put_resp_header(conn, "retry-after", Integer.to_string(max(div(ms + 999, 1000), 1)))

      _ ->
        conn
    end
  end

  defp put_retry_after(conn, _), do: conn

  defp send_json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(body))
  end
end
