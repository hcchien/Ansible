defmodule AnsibleRelay.Web.Controllers.V3NotificationsController do
  import Plug.Conn
  alias AnsibleRelay.{AccountNotifications, Repo}
  alias AnsibleRelay.Push.TokenRegistry
  alias AnsibleRelay.Web.Plugs.VerifyHostedSession

  def index(conn, params) do
    authenticated(conn, fn conn, did ->
      case AccountNotifications.list(did, params) do
        {:ok, data} -> json(conn, 200, AnsibleRelay.SafetyQueue.notify(data, did))
        {:error, _} -> json(conn, 422, %{error: "invalid_cursor"})
      end
    end)
  end

  def register(conn, params) do
    authenticated(conn, fn conn, did ->
      if valid_device?(params) and params["platform"] in ~w(apns fcm) and
           is_binary(params["push_token"]) and byte_size(params["push_token"]) in 1..4096 and
           is_list(params["categories"]) and
           Enum.all?(params["categories"], &(&1 in ~w(reply mention follow reaction))) do
        result =
          Repo.transaction(fn ->
            # A session controls its V3 account and same-device mapped bindings,
            # never an arbitrary body-supplied DID or another device's token.
            for old <- AccountNotifications.sources(did),
                do: TokenRegistry.unregister(old, params["device_id"])

            case TokenRegistry.register(%{
                   subject_did: did,
                   device_id: params["device_id"],
                   platform: params["platform"],
                   push_token: params["push_token"],
                   categories: params["categories"]
                 }) do
              {:ok, _} -> :ok
              {:error, reason} -> Repo.rollback(reason)
            end
          end)

        case result do
          {:ok, _} -> json(conn, 200, %{ok: true})
          _ -> json(conn, 422, %{error: "invalid_registration"})
        end
      else
        json(conn, 422, %{error: "invalid_registration"})
      end
    end)
  end

  def unregister(conn, params) do
    authenticated(conn, fn conn, did ->
      if valid_device?(params) do
        Repo.transaction(fn ->
          for account <- [did | AccountNotifications.sources(did)],
              do: TokenRegistry.unregister(account, params["device_id"])
        end)

        json(conn, 200, %{ok: true})
      else
        json(conn, 422, %{error: "invalid_device"})
      end
    end)
  end

  defp valid_device?(params),
    do: is_binary(params["device_id"]) and byte_size(params["device_id"]) in 1..255

  defp authenticated(conn, fun) do
    conn = VerifyHostedSession.call(conn, ["forum:read"])
    if conn.halted, do: conn, else: fun.(conn, conn.assigns.hosted_account.did)
  end

  defp json(conn, status, data),
    do:
      conn
      |> put_resp_header("cache-control", "no-store")
      |> put_resp_content_type("application/json")
      |> send_resp(status, Jason.encode!(data))
end
