defmodule AnsibleRelay.Web.Plugs.VerifyHostedSession do
  @moduledoc """
  Authenticates V3 Thin Client requests using either:
    * `Authorization: Bearer <token>` (iOS/Android Keychain/Keystore), or
    * `httpOnly` cookie `elix_session` (Web Browser).

  Assigns `:hosted_session`, `:hosted_account`, `:hosted_session_id`, and
  `:verified_did` on success, or halts with a reason-coded 401/403 JSON error.
  """

  import Plug.Conn

  alias AnsibleRelay.HostedCustody

  @session_cookie_name "elix_session"

  def cookie_name, do: @session_cookie_name

  def call(conn, required_scopes \\ []) when is_list(required_scopes) do
    verify(conn, required_scopes, &HostedCustody.get_session/1)
  end

  def home_reader(conn), do: verify(conn, ["forum:read"], &HostedCustody.read_session/1)

  defp verify(conn, required_scopes, lookup) do
    with {:ok, token} <- extract_token(conn),
         {:ok, %{session: session, account: account, session_id: session_id}} <-
           lookup.(token),
         :ok <- require_scopes(session.scopes, required_scopes) do
      conn
      |> assign(:hosted_session, session)
      |> assign(:hosted_account, account)
      |> assign(:hosted_session_id, session_id)
      |> assign(:hosted_session_token, token)
      |> assign(:verified_did, account.did)
    else
      {:error, :missing_scope} ->
        send_error(conn, 403, "missing_required_scope")

      _ ->
        send_error(conn, 401, "invalid_hosted_session")
    end
  end

  def extract_token(conn) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> token] when byte_size(token) > 0 ->
        {:ok, token}

      [] ->
        conn = fetch_cookies(conn)

        case conn.req_cookies[@session_cookie_name] || conn.cookies[@session_cookie_name] do
          token when is_binary(token) and byte_size(token) > 0 -> {:ok, token}
          _ -> {:error, :missing_token}
        end

      _ ->
        {:error, :invalid_authorization_header}
    end
  end

  defp require_scopes(_session_scopes, []), do: :ok

  defp require_scopes(session_scopes, required_scopes) do
    if MapSet.subset?(MapSet.new(required_scopes), MapSet.new(session_scopes || [])),
      do: :ok,
      else: {:error, :missing_scope}
  end

  defp send_error(conn, status, error) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(%{error: error}))
    |> halt()
  end
end
