defmodule AnsibleRelay.Web.Controllers.V3VerificationController do
  @moduledoc """
  V3 Phase 2 progressive verification funnel
  endpoints on Elix Core API.

  Routes:
    * `POST   /api/v3/verify/sms/start`        (Session + P0 `bind_phone`)
    * `POST   /api/v3/verify/sms/complete`     (Session → Lv.1 source grant + transfer invalidation)
    * `POST   /api/v3/verify/passport/complete` (Session + P0 `verify_document` → upgrades to Lv.2 + 90d transfer downgrade)
  """

  import Plug.Conn

  alias AnsibleRelay.{
    ClientIntegrity,
    HostedCustody,
    HostedQualifications,
    VerificationClient
  }

  alias AnsibleRelay.Web.Plugs.VerifyHostedSession

  # POST /api/v3/verify/oauth/start
  def oauth_start(conn, params) do
    conn = VerifyHostedSession.call(conn)

    if conn.halted do
      conn
    else
      account = conn.assigns.hosted_account

      with {:ok, _integrity} <-
             ClientIntegrity.verify(
               params["client_integrity"],
               "bind_oauth",
               %{remote_ip: remote_ip(conn)}
             ),
           {:ok, result} <-
             VerificationClient.oauth_start(
               params["provider"],
               account.did,
               params["redirect_uri"]
             ) do
        send_json(conn, 201, result)
      else
        {:error, status, payload} when is_integer(status) and is_map(payload) ->
          send_json(conn, status, payload)
      end
    end
  end

  # POST /api/v3/verify/oauth/complete
  def oauth_complete(conn, params) do
    conn = VerifyHostedSession.call(conn)

    if conn.halted do
      conn
    else
      account = conn.assigns.hosted_account
      allow_transfer = params["allow_transfer"] == true

      case VerificationClient.oauth_complete(
             params["provider"],
             account.did,
             params["code"],
             params["state"],
             params["redirect_uri"],
             allow_transfer
           ) do
        {:ok, result} ->
          finalize_verification(conn, account, 1, result)

        {:error, status, payload} ->
          send_json(conn, status, payload)
      end
    end
  end

  # POST /api/v3/verify/sms/start
  def sms_start(conn, params) do
    conn = VerifyHostedSession.call(conn)

    if conn.halted do
      conn
    else
      account = conn.assigns.hosted_account

      with :ok <- sms_enabled(),
           {:ok, _integrity} <-
             ClientIntegrity.verify(
               params["client_integrity"],
               "bind_phone",
               %{remote_ip: remote_ip(conn)}
             ),
           {:ok, result} <- VerificationClient.sms_start(account.did, params["phone"]) do
        send_json(conn, 201, result)
      else
        {:error, status, payload} when is_integer(status) and is_map(payload) ->
          send_sms_error(conn, status, payload)
      end
    end
  end

  # POST /api/v3/verify/sms/complete
  def sms_complete(conn, params) do
    conn = VerifyHostedSession.call(conn)

    if conn.halted do
      conn
    else
      account = conn.assigns.hosted_account
      allow_transfer = params["allow_transfer"] == true

      with :ok <- sms_enabled(),
           {:ok, result} <-
             VerificationClient.sms_complete(
               params["challenge_id"],
               account.did,
               params["code"],
               allow_transfer
             ) do
        finalize_verification(conn, account, 1, result)
      else
        {:error, status, payload} ->
          send_sms_error(conn, status, payload)
      end
    end
  end

  # The Issuer is the source of truth unless Relay is explicitly configured to
  # reject SMS verification before consuming a client integrity proof.
  defp sms_enabled do
    cfg = Application.get_env(:ansible_relay, :verification_service, [])

    if Keyword.get(cfg, :sms_enabled, true) == false do
      {:error, 503, %{"error" => "sms_unavailable"}}
    else
      :ok
    end
  end

  defp send_sms_error(conn, _status, %{"error" => "sms_unavailable"}),
    do: send_json(conn, 503, %{error: "sms_unavailable"})

  defp send_sms_error(conn, status, payload), do: send_json(conn, status, payload)

  # POST /api/v3/verify/passport/challenge
  def passport_challenge(conn, _params) do
    conn = VerifyHostedSession.call(conn)

    if conn.halted do
      conn
    else
      account = conn.assigns.hosted_account

      case VerificationClient.passport_challenge(account.did) do
        {:ok, result} ->
          send_json(conn, 201, result)

        {:error, status, payload} ->
          send_json(conn, status, payload)
      end
    end
  end

  # POST /api/v3/verify/passport/complete
  def passport_complete(conn, params) do
    conn = VerifyHostedSession.call(conn)

    if conn.halted do
      conn
    else
      account = conn.assigns.hosted_account
      allow_transfer = params["allow_transfer"] == true

      with {:ok, _integrity} <-
             ClientIntegrity.verify(
               params["client_integrity"],
               "verify_document",
               %{remote_ip: remote_ip(conn)}
             ),
           {:ok, result} <-
             VerificationClient.passport_complete(
               account.did,
               params["proof_envelope"],
               allow_transfer
             ) do
        finalize_verification(conn, account, 2, result)
      else
        {:error, status, payload} when is_integer(status) and is_map(payload) ->
          send_json(conn, status, payload)
      end
    end
  end

  defp finalize_verification(conn, account, earned_tier, result) do
    with true <-
           result["verified"] == true and result["account_id"] == account.did and
             result["trust_tier"] == earned_tier,
         {:ok, updated_account} <-
           HostedQualifications.grant(account.did, result["source"], earned_tier,
             verified_attributes: result["verified_attributes"] || [],
             expires_at: result["expires_at"],
             attribute_expires_at: result["attribute_expires_at"] || %{}
           ) do
      AnsibleRelay.Metrics.inc("elix_v3_verifications_total", %{
        tier: Integer.to_string(earned_tier),
        source: result["source"],
        outcome: "success"
      })

      finish_verification(conn, updated_account, result)
    else
      _ -> send_json(conn, 502, %{error: "invalid_verification_result"})
    end
  end

  defp finish_verification(conn, updated_account, result) do
    downgraded = result["downgraded_account_id"]

    if is_binary(downgraded) and downgraded != "" and downgraded != updated_account.did do
      _ = HostedQualifications.invalidate(downgraded, result["source"], "revoked")
    end

    resp = %{
      verified: true,
      source: result["source"],
      account: HostedCustody.public_account_view(updated_account),
      verified_attributes: updated_account.verified_attributes || [],
      transferred: result["transferred"] == true,
      downgraded_account_id: downgraded,
      cooldown_until: result["cooldown_until"]
    }

    # Pass minimal-disclosure Silent Wallet VCs straight through to the device
    # without persisting them on Elix Core API.
    resp =
      if is_list(result["silent_credentials"]) and result["silent_credentials"] != [] do
        Map.put(resp, :silent_credentials, result["silent_credentials"])
      else
        resp
      end

    send_json(conn, 200, resp)
  end

  defp remote_ip(conn) do
    case get_req_header(conn, "x-forwarded-for") do
      [forwarded | _] -> forwarded |> String.split(",") |> List.first() |> String.trim()
      _ -> conn.remote_ip |> :inet.ntoa() |> to_string()
    end
  end

  defp send_json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(body))
  end
end
