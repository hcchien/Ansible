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

  def create_op(conn, params) do
    mutate(conn, Map.put(params, "action", params["op_type"]), true)
  end

  def create_content(conn, params), do: mutate(conn, Map.put(params, "action", "insert"))
  def update_content(conn, params), do: mutate(conn, Map.put(params, "action", "update"))
  def delete_content(conn, params), do: mutate(conn, Map.put(params, "action", "delete"))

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
