defmodule AnsibleRelay.Web.Controllers.V3AuthController do
  @moduledoc """
  V3 Low-Friction `hosted_custody` authentication endpoints gated by the P0
  `ClientIntegrityVerifier` (App Attest / Play Integrity / reCAPTCHA Enterprise).

  Endpoints:
    * `POST /api/v3/auth/register` — P0 integrity gate (`auth_register`),
      creates a canonical `did:elix` `hosted_custody` account (`trust_tier: 0`),
      sets `httpOnly` `elix_session` cookie, and returns session metadata.
    * `POST /api/v3/auth/login` — P0 integrity gate (`auth_login`),
      authenticates an existing hosted account and issues a new session.
    * `GET  /api/v3/auth/me` — returns current account `did`, `handle`,
      `custody_class`, and `trust_tier` (`0`/`1`/`2`).
    * `POST /api/v3/auth/logout` — revokes current session and clears cookie.
  """

  import Plug.Conn

  alias AnsibleRelay.{ClientIntegrity, HostedCustody, V3EmailAuth, V3PasskeyAuth}
  alias AnsibleRelay.Web.Plugs.VerifyHostedSession

  # POST /api/v3/auth/register
  # Legacy unverified direct registration is disabled by default (fail-closed)
  # to prevent account impersonation. Production clients MUST use WebAuthn
  # Passkey (`/api/v3/auth/passkey/*`) or verified Email OTP (`/api/v3/auth/email/*`).
  def register(conn, params) do
    if not Application.get_env(:ansible_relay, :allow_unverified_hosted_auth, false) do
      send_json(conn, 403, %{
        error: "unverified_direct_auth_disabled",
        detail:
          "Direct unverified registration is disabled. Use WebAuthn Passkey (/api/v3/auth/passkey/register/options) or verified Email OTP (/api/v3/auth/email/start)."
      })
    else
      do_legacy_register(conn, params)
    end
  end

  defp do_legacy_register(conn, params) do
    client_type = normalize_client_type(params["client_type"])

    with {:ok, integrity} <-
           ClientIntegrity.verify(
             params["client_integrity"],
             "auth_register",
             %{remote_ip: remote_ip(conn)}
           ),
         {:ok, account} <- HostedCustody.register(params),
         {:ok, session_bundle} <-
           HostedCustody.create_session(account, client_type, integrity.platform) do
      AnsibleRelay.Metrics.inc("elix_v3_registrations_total", %{client_type: client_type})

      conn
      |> maybe_set_session_cookie(client_type, session_bundle)
      |> send_json(201, auth_response(account, session_bundle, integrity, client_type))
    else
      {:error, status, payload} when is_integer(status) and is_map(payload) ->
        send_json(conn, status, payload)

      {:error, :self_custody_handle_protected} ->
        send_json(conn, 409, %{
          error: "self_custody_handle_protected",
          detail: "Handle belongs to a self-custody identity and cannot be downgraded."
        })

      {:error, reason} when reason in [:handle_taken, :account_already_exists, :duplicate_did] ->
        send_json(conn, 409, %{error: Atom.to_string(reason)})

      {:error, :hosted_custody_unconfigured} ->
        send_json(conn, 503, %{error: "hosted_custody_unconfigured"})

      {:error, reason} ->
        send_json(conn, 422, %{error: Atom.to_string(reason)})
    end
  end

  # POST /api/v3/auth/login
  # Disabled by default (fail-closed) because raw `auth_subject` lookup without
  # cryptographic or inbox ownership proof allows trivial account takeover.
  def login(conn, params) do
    if not Application.get_env(:ansible_relay, :allow_unverified_hosted_auth, false) do
      send_json(conn, 403, %{
        error: "unverified_direct_auth_disabled",
        detail:
          "Direct unverified login is disabled to prevent account takeover. Use WebAuthn Passkey (/api/v3/auth/passkey/login/options) or verified Email OTP (/api/v3/auth/email/start)."
      })
    else
      do_legacy_login(conn, params)
    end
  end

  defp do_legacy_login(conn, params) do
    client_type = normalize_client_type(params["client_type"])

    with {:ok, integrity} <-
           ClientIntegrity.verify(
             params["client_integrity"],
             "auth_login",
             %{remote_ip: remote_ip(conn)}
           ),
         {:ok, account} <- HostedCustody.authenticate(params),
         {:ok, session_bundle} <-
           HostedCustody.create_session(account, client_type, integrity.platform) do
      conn
      |> maybe_set_session_cookie(client_type, session_bundle)
      |> send_json(200, auth_response(account, session_bundle, integrity, client_type))
    else
      {:error, status, payload} when is_integer(status) and is_map(payload) ->
        send_json(conn, status, payload)

      {:error, :account_not_found} ->
        send_json(conn, 401, %{error: "invalid_credentials"})

      {:error, reason} ->
        send_json(conn, 422, %{error: Atom.to_string(reason)})
    end
  end

  # POST /api/v3/auth/passkey/register/options
  def passkey_register_options(conn, params) do
    case V3PasskeyAuth.register_options(params["handle"]) do
      {:ok, payload} ->
        send_json(conn, 200, payload)

      {:error, :self_custody_handle_protected} ->
        send_json(conn, 409, %{
          error: "self_custody_handle_protected",
          detail: "Handle belongs to a self-custody identity and cannot be downgraded."
        })

      {:error, :handle_taken} ->
        send_json(conn, 409, %{error: "handle_taken"})

      {:error, reason} ->
        send_json(conn, 422, %{error: Atom.to_string(reason)})
    end
  end

  # POST /api/v3/auth/passkey/register/verify
  def passkey_register_verify(conn, params) do
    client_type = normalize_client_type(params["client_type"])

    with {:ok, integrity} <-
           ClientIntegrity.verify(
             params["client_integrity"],
             "auth_register",
             %{remote_ip: remote_ip(conn)}
           ),
         {:ok, account, cred} <-
           V3PasskeyAuth.verify_register(
             params["challenge_id"],
             params["credential"],
             label: params["label"]
           ),
         {:ok, session_bundle} <-
           HostedCustody.create_session(account, client_type, integrity.platform) do
      AnsibleRelay.Metrics.inc("elix_v3_registrations_total", %{client_type: client_type})

      body =
        auth_response(account, session_bundle, integrity, client_type)
        |> Map.put(:passkey, %{
          credential_id: Base.url_encode64(cred.credential_id, padding: false),
          transports: cred.transports
        })

      conn
      |> maybe_set_session_cookie(client_type, session_bundle)
      |> send_json(201, body)
    else
      {:error, status, payload} when is_integer(status) and is_map(payload) ->
        send_json(conn, status, payload)

      {:error, :self_custody_handle_protected} ->
        send_json(conn, 409, %{
          error: "self_custody_handle_protected",
          detail: "Handle belongs to a self-custody identity and cannot be downgraded."
        })

      {:error, reason}
      when reason in [
             :handle_taken,
             :account_already_exists,
             :duplicate_did,
             :credential_already_bound
           ] ->
        send_json(conn, 409, %{error: Atom.to_string(reason)})

      {:error, :hosted_custody_unconfigured} ->
        send_json(conn, 503, %{error: "hosted_custody_unconfigured"})

      {:error, reason}
      when reason in [:invalid_challenge, :expired_challenge, :consumed_challenge] ->
        send_json(conn, 401, %{error: Atom.to_string(reason)})

      {:error, reason} ->
        send_json(conn, 422, %{error: Atom.to_string(reason)})
    end
  end

  # POST /api/v3/auth/passkey/login/options
  def passkey_login_options(conn, params) do
    case V3PasskeyAuth.login_options(params["handle"]) do
      {:ok, payload} ->
        send_json(conn, 200, payload)

      {:error, :account_not_found} ->
        send_json(conn, 404, %{error: "account_not_found"})

      {:error, :passkey_not_enrolled} ->
        send_json(conn, 409, %{error: "passkey_not_enrolled"})

      {:error, reason} ->
        send_json(conn, 422, %{error: Atom.to_string(reason)})
    end
  end

  # POST /api/v3/auth/passkey/login/verify
  def passkey_login_verify(conn, params) do
    client_type = normalize_client_type(params["client_type"])

    with {:ok, integrity} <-
           ClientIntegrity.verify(
             params["client_integrity"],
             "auth_login",
             %{remote_ip: remote_ip(conn)}
           ),
         {:ok, account, cred} <-
           V3PasskeyAuth.verify_login(params["challenge_id"], params["credential"]),
         {:ok, session_bundle} <-
           HostedCustody.create_session(account, client_type, integrity.platform) do
      body =
        auth_response(account, session_bundle, integrity, client_type)
        |> Map.put(:passkey, %{
          credential_id: Base.url_encode64(cred.credential_id, padding: false),
          sign_count: cred.sign_count
        })

      conn
      |> maybe_set_session_cookie(client_type, session_bundle)
      |> send_json(200, body)
    else
      {:error, status, payload} when is_integer(status) and is_map(payload) ->
        send_json(conn, status, payload)

      {:error, reason}
      when reason in [
             :unknown_credential,
             :invalid_challenge,
             :expired_challenge,
             :consumed_challenge,
             :credential_account_mismatch,
             :sign_count_replay,
             :invalid_assertion
           ] ->
        send_json(conn, 401, %{error: Atom.to_string(reason)})

      {:error, reason} ->
        send_json(conn, 422, %{error: Atom.to_string(reason)})
    end
  end

  # POST /api/v3/auth/email/start
  def email_start(conn, params) do
    with {:ok, _integrity} <-
           ClientIntegrity.verify(
             params["client_integrity"],
             "auth_email_otp",
             %{remote_ip: remote_ip(conn)}
           ),
         {:ok, challenge} <- V3EmailAuth.start(params) do
      send_json(conn, 201, challenge)
    else
      {:error, status, payload} when is_integer(status) and is_map(payload) ->
        send_json(conn, status, payload)

      {:error, :email_otp_unconfigured} ->
        send_json(conn, 503, %{error: "email_otp_unconfigured"})

      {:error, :self_custody_handle_protected} ->
        send_json(conn, 409, %{error: "self_custody_handle_protected"})

      {:error, :handle_taken} ->
        send_json(conn, 409, %{error: "handle_taken"})

      {:error, {:email_delivery_failed, _reason}} ->
        send_json(conn, 503, %{error: "email_delivery_failed"})

      {:error, reason} ->
        send_json(conn, 422, %{error: Atom.to_string(reason)})
    end
  end

  # POST /api/v3/auth/email/verify
  def email_verify(conn, params) do
    client_type = normalize_client_type(params["client_type"])

    with {:ok, integrity} <-
           ClientIntegrity.verify(
             params["client_integrity"],
             "auth_email_verify",
             %{remote_ip: remote_ip(conn)}
           ),
         {:ok, account} <-
           V3EmailAuth.verify(params["challenge_id"], params["email"], params["code"]),
         {:ok, session_bundle} <-
           HostedCustody.create_session(account, client_type, integrity.platform) do
      status = if params["purpose"] == "register", do: 201, else: 200

      conn
      |> maybe_set_session_cookie(client_type, session_bundle)
      |> send_json(status, auth_response(account, session_bundle, integrity, client_type))
    else
      {:error, status, payload} when is_integer(status) and is_map(payload) ->
        send_json(conn, status, payload)

      {:error, reason}
      when reason in [
             :invalid_challenge,
             :expired_challenge,
             :consumed_challenge,
             :invalid_code,
             :account_not_found
           ] ->
        send_json(conn, 401, %{error: Atom.to_string(reason)})

      {:error, :too_many_attempts} ->
        send_json(conn, 429, %{error: "too_many_attempts"})

      {:error, reason}
      when reason in [:handle_taken, :account_already_exists, :self_custody_handle_protected] ->
        send_json(conn, 409, %{error: Atom.to_string(reason)})

      {:error, reason} ->
        send_json(conn, 422, %{error: Atom.to_string(reason)})
    end
  end

  # GET /api/v3/auth/me
  def me(conn, _params) do
    conn = VerifyHostedSession.call(conn)

    if conn.halted do
      conn
    else
      account = conn.assigns.hosted_account
      session = conn.assigns.hosted_session

      send_json(conn, 200, %{
        account: HostedCustody.public_account_view(account),
        session: %{
          session_id: conn.assigns.hosted_session_id,
          can_review_safety: AnsibleRelay.SafetyQueue.admin?(account.did),
          can_moderate:
            AnsibleRelay.ForumHost.Moderation.can_moderate?(account.did, session.scopes),
          client_type: session.client_type,
          integrity_platform: session.integrity_platform,
          scopes: session.scopes,
          expires_at: DateTime.to_iso8601(session.expires_at)
        }
      })
    end
  end

  # POST /api/v3/auth/logout
  def logout(conn, _params) do
    conn = VerifyHostedSession.call(conn)

    if conn.halted do
      conn
    else
      _ = HostedCustody.revoke_session(conn.assigns.hosted_session_token)

      conn
      |> clear_session_cookie()
      |> send_json(200, %{revoked: true})
    end
  end

  defp auth_response(account, session_bundle, integrity, client_type) do
    session_payload = %{
      session_id: session_bundle.session_id,
      can_review_safety: AnsibleRelay.SafetyQueue.admin?(account.did),
      can_moderate:
        AnsibleRelay.ForumHost.Moderation.can_moderate?(
          account.did,
          session_bundle.session.scopes
        ),
      client_type: client_type,
      integrity_platform: integrity.platform,
      integrity_verdict: integrity.verdict,
      scopes: session_bundle.session.scopes,
      expires_at: DateTime.to_iso8601(session_bundle.session.expires_at)
    }

    # Native clients persist the opaque token in Keychain/Keystore; web
    # browsers use the httpOnly cookie (token is omitted for web clients to
    # prevent localStorage persistence of auth credentials).
    session_payload =
      if client_type == "web" do
        session_payload
      else
        Map.put(session_payload, :session_token, session_bundle.token)
      end

    %{
      account: HostedCustody.public_account_view(account),
      session: session_payload
    }
  end

  defp maybe_set_session_cookie(conn, "web", session_bundle) do
    max_age =
      max(DateTime.diff(session_bundle.session.expires_at, DateTime.utc_now(), :second), 0)

    put_resp_cookie(conn, VerifyHostedSession.cookie_name(), session_bundle.token,
      http_only: true,
      same_site: "Lax",
      secure: secure_cookie?(conn),
      path: "/",
      max_age: max_age
    )
  end

  defp maybe_set_session_cookie(conn, _native_client, _session_bundle), do: conn

  defp clear_session_cookie(conn) do
    delete_resp_cookie(conn, VerifyHostedSession.cookie_name(),
      http_only: true,
      same_site: "Lax",
      secure: secure_cookie?(conn),
      path: "/"
    )
  end

  defp secure_cookie?(conn) do
    conn.scheme == :https or
      get_req_header(conn, "x-forwarded-proto") == ["https"]
  end

  defp normalize_client_type(type) when type in ~w(web ios android), do: type
  defp normalize_client_type(_), do: "web"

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
