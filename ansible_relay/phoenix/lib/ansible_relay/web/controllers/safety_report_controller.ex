defmodule AnsibleRelay.Web.Controllers.SafetyReportController do
  import Plug.Conn

  alias AnsibleRelay.{SafetyReportIntent, SafetyReports}
  alias AnsibleRelay.ReadModel.Queries
  alias AnsibleRelay.Web.Plugs.VerifyHostedSession

  # Native hosted accounts authenticate with their session, not the retired
  # client-side DID signing path. Never accept reporter/author assertions.
  def create_hosted(conn, params) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> token] when byte_size(token) > 0 ->
        conn = VerifyHostedSession.call(conn)
        if conn.halted, do: conn, else: hosted_report(conn, params)

      _ ->
        send_json(conn, 401, %{error: "native_session_required"})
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

    if valid do
      case Queries.content(type, id) do
        nil ->
          send_json(conn, 404, %{error: "content_not_found"})

        item ->
          send_result(
            conn,
            SafetyReports.create(
              %{
                event_type: params["event_type"],
                reporter_did: conn.assigns.verified_did,
                subject_did: item.author_did,
                target_kind: if(type in ~w(murmur note context_note), do: "content", else: type),
                target_ref: type <> ":" <> id,
                reason_code: params["reason_code"],
                note: note
              },
              rate_limit: true
            )
          )
      end
    else
      send_json(conn, 422, %{error: "invalid_safety_event"})
    end
  end

  def create(conn, params) do
    case SafetyReportIntent.verify(params) do
      {:ok, attrs} ->
        send_result(conn, SafetyReports.create(attrs))

      {:error, :audience_mismatch} ->
        send_json(conn, 403, %{error: "audience_mismatch"})

      {:error, reason} when reason in [:invalid_signature, :missing_signature, :unknown_did] ->
        send_json(conn, 401, %{error: "invalid_signature"})

      {:error, reason} ->
        send_json(conn, 422, %{error: Atom.to_string(reason)})
    end
  end

  defp send_result(conn, {:ok, :created, event}), do: send_json(conn, 201, %{event: event})
  defp send_result(conn, {:ok, :duplicate, event}), do: send_json(conn, 200, %{event: event})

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
