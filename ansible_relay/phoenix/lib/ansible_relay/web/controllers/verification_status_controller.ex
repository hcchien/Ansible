defmodule AnsibleRelay.Web.Controllers.VerificationStatusController do
  @moduledoc "Authenticated, invalidation-only events from the isolated Verification service."
  import Plug.Conn
  alias AnsibleRelay.HostedQualifications

  def update(conn, params) do
    token = Application.get_env(:ansible_relay, :verification_events_token)

    cond do
      not is_binary(token) or byte_size(token) < 32 ->
        reply(conn, 503, %{error: "verification_events_unconfigured"})

      not authorized?(conn, token) ->
        reply(conn, 401, %{error: "unauthorized"})

      not is_binary(params["account_id"]) or
          not String.starts_with?(params["account_id"], "did:elix:") ->
        reply(conn, 422, %{error: "invalid_account_id"})

      true ->
        case HostedQualifications.invalidate(
               params["account_id"],
               params["source"],
               params["status"],
               params["attribute"]
             ) do
          {:ok, _} -> reply(conn, 200, %{accepted: true})
          # Retry-safe even if the account has already been removed.
          {:error, :not_found} -> reply(conn, 200, %{accepted: true})
          {:error, reason} -> reply(conn, 422, %{error: to_string(reason)})
        end
    end
  end

  defp authorized?(conn, expected) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> supplied] -> Plug.Crypto.secure_compare(supplied, expected)
      _ -> false
    end
  end

  defp reply(conn, status, payload) do
    conn |> put_resp_content_type("application/json") |> send_resp(status, Jason.encode!(payload))
  end
end
