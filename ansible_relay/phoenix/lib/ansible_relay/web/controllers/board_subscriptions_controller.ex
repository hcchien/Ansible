defmodule AnsibleRelay.Web.Controllers.BoardSubscriptionsController do
  import Plug.Conn
  alias AnsibleRelay.BoardSubscriptions
  alias AnsibleRelay.Web.Plugs.VerifyHostedSession

  def index(conn, _params) do
    authenticated(conn, fn conn, account ->
      json(conn, 200, %{board_ids: BoardSubscriptions.list(account.id)})
    end)
  end

  def update(conn, params) do
    authenticated(conn, fn conn, account ->
      cond do
        not valid_origin?(conn) ->
          json(conn, 403, %{error: "invalid_origin"})

        not (is_binary(params["board_id"]) and byte_size(params["board_id"]) in 1..250 and
                 is_boolean(params["subscribed"])) ->
          json(conn, 422, %{error: "invalid_subscription"})

        true ->
          case BoardSubscriptions.set(account.id, params["board_id"], params["subscribed"]) do
            {:ok, receipt} -> json(conn, 200, receipt)
            {:error, reason} -> json(conn, 404, %{error: reason})
          end
      end
    end)
  end

  defp valid_origin?(conn) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> _] ->
        true

      _ ->
        origins =
          Application.get_env(:ansible_relay, :web_allowed_origins, [
            "http://localhost:5173",
            "http://127.0.0.1:5173"
          ])

        case get_req_header(conn, "origin") do
          [origin] -> origin in origins
          _ -> false
        end
    end
  end

  defp authenticated(conn, fun) do
    conn =
      conn
      |> put_resp_header("cache-control", "private, no-store")
      |> VerifyHostedSession.call(["forum:read"])

    if conn.halted, do: conn, else: fun.(conn, conn.assigns.hosted_account)
  end

  defp json(conn, status, data),
    do:
      conn |> put_resp_content_type("application/json") |> send_resp(status, Jason.encode!(data))
end
