defmodule AnsibleRelay.Web.Controllers.SafetyReportController do
  import Plug.Conn

  alias AnsibleRelay.SafetyReportIntent
  alias AnsibleRelay.ReadModel.Queries
  alias AnsibleRelay.Web.Plugs.VerifyHostedSession

  alias AnsibleRelay.SafetyQueue

  def review(conn, action) do
    scopes = if action == :decide, do: ["forum:read", "forum:delete"], else: ["forum:read"]

    conn =
      conn
      |> put_resp_header("cache-control", "private, no-store")
      |> VerifyHostedSession.call(scopes)

    cond do
      conn.halted ->
        conn

      not SafetyQueue.admin?(conn.assigns.verified_did) ->
        send_json(conn, 403, %{error: "safety_admin_required"})

      action == :decide and not permitted_origin?(conn) ->
        send_json(conn, 403, %{error: "invalid_origin"})

      true ->
        did = conn.assigns.verified_did

        result =
          if action == :list,
            do: SafetyQueue.page(did, conn.query_params),
            else: SafetyQueue.decide(did, conn.body_params)

        if action == :list, do: SafetyQueue.check_overdue()

        case result do
          {:ok, data} -> send_json(conn, 200, data)
          {:error, :already_closed} -> send_json(conn, 409, %{error: "already_closed"})
          {:error, :forbidden} -> send_json(conn, 403, %{error: "not_board_moderator"})
          _ -> send_json(conn, 422, %{error: "invalid_decision"})
        end
    end
  end

  defp permitted_origin?(conn) do
    case get_req_header(conn, "origin") do
      [origin] ->
        origin in Application.get_env(:ansible_relay, :web_allowed_origins, [
          "http://localhost:5173",
          "http://127.0.0.1:5173"
        ])

      [] ->
        match?(["Bearer " <> _], get_req_header(conn, "authorization"))

      _ ->
        false
    end
  end

  # Native and web hosted accounts use their session, never reporter/author
  # assertions. Cookie writes require an explicitly allowlisted Origin.
  def create_hosted(conn, params) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> token] when byte_size(token) > 0 ->
        conn = VerifyHostedSession.call(conn)
        if conn.halted, do: conn, else: hosted_report(conn, params)

      [] ->
        case VerifyHostedSession.extract_token(conn) do
          {:ok, _cookie} ->
            cond do
              not permitted_origin?(conn) ->
                send_json(conn, 403, %{error: "invalid_origin"})

              not json_request?(conn) ->
                send_json(conn, 415, %{error: "unsupported_media_type"})

              true ->
                conn =
                  conn
                  |> put_resp_header("cache-control", "private, no-store")
                  |> VerifyHostedSession.call()

                if conn.halted, do: conn, else: hosted_report(conn, params)
            end

          _ ->
            send_json(conn, 401, %{error: "native_session_required"})
        end

      _ ->
        send_json(conn, 401, %{error: "native_session_required"})
    end
  end

  defp json_request?(conn) do
    case get_req_header(conn, "content-type") do
      [type] ->
        type |> String.split(";", parts: 2) |> hd() |> String.trim() |> String.downcase() ==
          "application/json"

      _ ->
        false
    end
  end

  defp hosted_report(conn, params) do
    type = params["entity_type"]
    id = params["entity_id"]
    note = params["note"]

    valid =
      params["event_type"] in ~w(report_content block_user) and
        type in ~w(thread post comment murmur note context_note profile) and
        is_binary(id) and byte_size(id) in 1..512 and
        (is_nil(note) or (is_binary(note) and String.length(note) <= 2000)) and
        not Enum.any?(
          ~w(reporter_did subject_did reporterDid subjectDid),
          &Map.has_key?(params, &1)
        )

    details = AnsibleRelay.ReportDetails.parse(params, params["reason_code"])

    cond do
      not valid ->
        send_json(conn, 422, %{error: "invalid_safety_event"})

      match?({:error, _}, details) ->
        {:error, reason} = details
        send_json(conn, 422, %{error: Atom.to_string(reason)})

      true ->
        {:ok, details} = details

        case Queries.content(type, id) do
          nil ->
            send_json(conn, 404, %{error: "content_not_found"})

          item ->
            send_result(
              conn,
              AnsibleRelay.ReportRouting.platform(
                Map.merge(details, %{
                  event_type: params["event_type"],
                  reporter_did: conn.assigns.verified_did,
                  subject_did: item.author_did,
                  target_kind:
                    if(type in ~w(murmur note context_note), do: "content", else: type),
                  target_ref: type <> ":" <> id,
                  reason_code: params["reason_code"],
                  note: note
                }),
                item,
                rate_limit: true
              )
            )
        end
    end
  end

  def create(conn, params) do
    case SafetyReportIntent.verify(params) do
      {:ok, attrs} ->
        case AnsibleRelay.ReportDetails.parse(params["report"] || %{}, attrs[:reason_code]) do
          {:ok, details} ->
            send_result(
              conn,
              AnsibleRelay.ReportRouting.signed_platform(Map.merge(attrs, details))
            )

          {:error, reason} ->
            send_json(conn, 422, %{error: Atom.to_string(reason)})
        end

      {:error, :audience_mismatch} ->
        send_json(conn, 403, %{error: "audience_mismatch"})

      {:error, reason} when reason in [:invalid_signature, :missing_signature, :unknown_did] ->
        send_json(conn, 401, %{error: "invalid_signature"})

      {:error, reason} ->
        send_json(conn, 422, %{error: Atom.to_string(reason)})
    end
  end

  defp send_result(conn, {:ok, :created, event}),
    do: send_json(conn, 201, %{event: AnsibleRelay.ReportRouting.safety_json(event)})

  defp send_result(conn, {:ok, :duplicate, event}),
    do: send_json(conn, 200, %{event: AnsibleRelay.ReportRouting.safety_json(event)})

  defp send_result(conn, {:error, :rate_limited, detail}),
    do:
      send_json(conn, 429, %{error: "report_rate_limited", retry_after_ms: detail.retry_after_ms})

  defp send_result(conn, {:error, reason}) when is_atom(reason),
    do: send_json(conn, 422, %{error: Atom.to_string(reason)})

  defp send_result(conn, {:error, _changeset}),
    do: send_json(conn, 422, %{error: "invalid_safety_event"})

  defp send_json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(body))
  end
end
