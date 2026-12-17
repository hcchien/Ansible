defmodule AnsibleRelay.Web.Controllers.LegacyClaimController do
  import Plug.Conn
  alias AnsibleRelay.{AbuseDetector, LegacyClaim}
  alias AnsibleRelay.Web.Plugs.VerifyHostedSession

  def call(conn, action) do
    conn =
      conn
      |> put_resp_header("cache-control", "private, no-store")
      |> VerifyHostedSession.call(["forum:read", "forum:post"])

    cond do
      conn.halted ->
        conn

      action == :status ->
        json(conn, 200, %{
          target_did: conn.assigns.hosted_account.did,
          claims: LegacyClaim.receipts(conn.assigns.hosted_account.did)
        })

      not match?(["Bearer " <> _], get_req_header(conn, "authorization")) ->
        json(conn, 403, %{error: :original_device_required})

      AbuseDetector.check_did(conn.assigns.hosted_account.did) != :ok ->
        json(conn, 429, %{error: :rate_limited})

      true ->
        case LegacyClaim.request(conn.assigns.hosted_session, conn.body_params) do
          {:ok, body} -> json(conn, 200, body)
          {:error, reason} -> json(conn, 409, %{error: reason})
        end
    end
  rescue
    _ -> json(conn, 503, %{error: :claim_unavailable})
  end

  defp json(conn, status, data),
    do:
      conn |> put_resp_content_type("application/json") |> send_resp(status, Jason.encode!(data))
end
