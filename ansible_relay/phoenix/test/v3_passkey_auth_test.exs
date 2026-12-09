defmodule AnsibleRelay.V3PasskeyAuthTest do
  use ExUnit.Case, async: false
  use Plug.Test

  alias AnsibleRelay.{HostedCustody, HostedQualifications, IdentityCache, Repo}
  alias AnsibleRelay.Db.HostedPasskeyCredential
  alias AnsibleRelay.Web.Router

  @router_opts Router.init([])

  defp b64(x), do: Base.url_encode64(x, padding: false)
  defp bytes(x), do: %CBOR.Tag{tag: :bytes, value: x}

  defp post_json(path, body, headers \\ []) do
    Enum.reduce(headers, conn(:post, path, Jason.encode!(body)), fn {k, v}, c ->
      put_req_header(c, k, v)
    end)
    |> put_req_header("content-type", "application/json")
    |> Router.call(@router_opts)
  end

  defp get_with_cookie(path, cookie_token) do
    conn(:get, path)
    |> put_req_header("cookie", "elix_session=#{cookie_token}")
    |> Router.call(@router_opts)
  end

  defp build_registration_credential(challenge_b64, origin \\ "https://elix.cool") do
    {<<4, x::binary-size(32), y::binary-size(32)>>, priv_key} =
      :crypto.generate_key(:ecdh, :secp256r1)

    cred_id = :crypto.strong_rand_bytes(32)
    cose = CBOR.encode(%{1 => 2, 3 => -7, -1 => 1, -2 => bytes(x), -3 => bytes(y)})

    # UP + UV + AT flags (0x45), sign_count = 0, aaguid = 16 zero bytes
    auth_data =
      :crypto.hash(:sha256, "elix.cool") <>
        <<0x45, 0::32, 0::128, byte_size(cred_id)::16>> <> cred_id <> cose

    attestation =
      CBOR.encode(%{"fmt" => "none", "attStmt" => %{}, "authData" => bytes(auth_data)})

    client_data =
      Jason.encode!(%{
        type: "webauthn.create",
        challenge: challenge_b64,
        origin: origin,
        crossOrigin: false
      })

    credential = %{
      "id" => b64(cred_id),
      "rawId" => b64(cred_id),
      "type" => "public-key",
      "response" => %{
        "attestationObject" => b64(attestation),
        "clientDataJSON" => b64(client_data),
        "transports" => ["hybrid", "internal"]
      }
    }

    %{cred_id: cred_id, priv_key: priv_key, credential: credential}
  end

  defp build_assertion_credential(
         cred_id,
         priv_key,
         challenge_b64,
         sign_count,
         origin \\ "https://elix.cool"
       ) do
    client_data =
      Jason.encode!(%{
        type: "webauthn.get",
        challenge: challenge_b64,
        origin: origin,
        crossOrigin: false
      })

    # UP + UV flags (0x05)
    auth_data = :crypto.hash(:sha256, "elix.cool") <> <<0x05, sign_count::32>>

    signature =
      :crypto.sign(:ecdsa, :sha256, auth_data <> :crypto.hash(:sha256, client_data), [
        priv_key,
        :secp256r1
      ])

    %{
      "id" => b64(cred_id),
      "rawId" => b64(cred_id),
      "type" => "public-key",
      "response" => %{
        "authenticatorData" => b64(auth_data),
        "clientDataJSON" => b64(client_data),
        "signature" => b64(signature)
      }
    }
  end

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})

    case IdentityCache.start_link([]) do
      {:ok, _} -> :ok
      {:error, {:already_started, _}} -> :ok
    end

    prev_integrity = Application.get_env(:ansible_relay, :client_integrity)
    prev_origins = Application.get_env(:ansible_relay, :web_allowed_origins)

    Application.put_env(:ansible_relay, :client_integrity,
      enabled: false,
      allow_dev_bypass: true
    )

    Application.put_env(:ansible_relay, :web_allowed_origins, [
      "https://elix.cool",
      "https://www.elix.cool"
    ])

    on_exit(fn ->
      if is_nil(prev_integrity) do
        Application.delete_env(:ansible_relay, :client_integrity)
      else
        Application.put_env(:ansible_relay, :client_integrity, prev_integrity)
      end

      if is_nil(prev_origins) do
        Application.delete_env(:ansible_relay, :web_allowed_origins)
      else
        Application.put_env(:ansible_relay, :web_allowed_origins, prev_origins)
      end
    end)

    :ok
  end

  test "register options omit authenticatorAttachment to allow native cross-device Hybrid QR" do
    handle = "pk_qr_#{System.unique_integer([:positive])}"
    resp = post_json("/api/v3/auth/passkey/register/options", %{"handle" => handle})
    assert resp.status == 200
    body = Jason.decode!(resp.resp_body)

    assert is_binary(body["challenge_id"])
    assert body["publicKey"]["rp"]["id"] == "elix.cool"
    assert body["publicKey"]["user"]["name"] == handle
    selection = body["publicKey"]["authenticatorSelection"]
    assert selection["residentKey"] == "preferred"
    assert selection["userVerification"] == "preferred"
    refute Map.has_key?(selection, "authenticatorAttachment")
  end

  test "full Passkey registration and discoverable cross-device login flow" do
    handle = "pk_user_#{System.unique_integer([:positive])}"

    # 1. Start registration
    opt_resp = post_json("/api/v3/auth/passkey/register/options", %{"handle" => handle})
    assert opt_resp.status == 200
    opts = Jason.decode!(opt_resp.resp_body)

    # Simulate registration from www.elix.cool (multi-origin under rp_id elix.cool)
    %{cred_id: cred_id, priv_key: priv_key, credential: reg_cred} =
      build_registration_credential(opts["publicKey"]["challenge"], "https://www.elix.cool")

    # 2. Finish registration
    reg_resp =
      post_json("/api/v3/auth/passkey/register/verify", %{
        "challenge_id" => opts["challenge_id"],
        "credential" => reg_cred,
        "client_type" => "web"
      })

    assert reg_resp.status == 201
    reg_body = Jason.decode!(reg_resp.resp_body)
    assert reg_body["account"]["handle"] == handle
    assert reg_body["account"]["custody_class"] == "hosted_custody"
    assert reg_body["account"]["trust_tier"] == 0
    assert reg_body["account"]["verified_attributes"] == []
    assert String.starts_with?(reg_body["account"]["did"], "did:elix:z")
    assert reg_body["passkey"]["transports"] == ["hybrid", "internal"]
    assert reg_resp.resp_cookies["elix_session"].http_only == true

    # Qualification lifetime is independent of the session and of WebAuthn
    # authentication. Expire the first session before the real login ceremony.
    {:ok, verified} =
      HostedQualifications.grant(reg_body["account"]["did"], "passport_nfc", 2,
        verified_attributes: ["age_18_plus"],
        expires_at: DateTime.add(DateTime.utc_now(), 3600)
      )

    {:ok, %{session: first_session}} =
      HostedCustody.get_session(reg_resp.resp_cookies["elix_session"].value)

    first_session
    |> AnsibleRelay.Db.HostedSession.changeset(%{
      expires_at: DateTime.add(DateTime.utc_now(), -1)
    })
    |> Repo.update!()

    # Challenge is single-use
    replay_reg =
      post_json("/api/v3/auth/passkey/register/verify", %{
        "challenge_id" => opts["challenge_id"],
        "credential" => reg_cred,
        "client_type" => "web"
      })

    assert replay_reg.status == 401
    assert Jason.decode!(replay_reg.resp_body)["error"] == "consumed_challenge"

    # 3. Discoverable login (no handle supplied — enables native cross-device QR!)
    login_opt_resp = post_json("/api/v3/auth/passkey/login/options", %{})
    assert login_opt_resp.status == 200
    login_opts = Jason.decode!(login_opt_resp.resp_body)
    assert login_opts["publicKey"]["allowCredentials"] == []

    assertion1 =
      build_assertion_credential(cred_id, priv_key, login_opts["publicKey"]["challenge"], 5)

    login_resp =
      post_json("/api/v3/auth/passkey/login/verify", %{
        "challenge_id" => login_opts["challenge_id"],
        "credential" => assertion1,
        "client_type" => "web"
      })

    assert login_resp.status == 200
    login_body = Jason.decode!(login_resp.resp_body)
    assert login_body["account"]["did"] == reg_body["account"]["did"]
    assert login_body["passkey"]["sign_count"] == 5
    assert login_body["account"]["trust_tier"] == 2
    assert login_body["account"]["verified_attributes"] == ["age_18_plus"]

    assert Repo.get!(AnsibleRelay.Db.HostedAccount, verified.id).verification_grants ==
             verified.verification_grants

    session_cookie = login_resp.resp_cookies["elix_session"].value
    me_resp = get_with_cookie("/api/v3/auth/me", session_cookie)
    assert me_resp.status == 200
    assert Jason.decode!(me_resp.resp_body)["account"]["handle"] == handle

    # 4. Sign-count replay rejection (sign_count <= 5 must fail)
    login_opt2 = post_json("/api/v3/auth/passkey/login/options", %{"handle" => handle})
    assert login_opt2.status == 200
    login_opts2 = Jason.decode!(login_opt2.resp_body)
    assert length(login_opts2["publicKey"]["allowCredentials"]) == 1

    replayed_assertion =
      build_assertion_credential(cred_id, priv_key, login_opts2["publicKey"]["challenge"], 4)

    replay_resp =
      post_json("/api/v3/auth/passkey/login/verify", %{
        "challenge_id" => login_opts2["challenge_id"],
        "credential" => replayed_assertion,
        "client_type" => "ios"
      })

    assert replay_resp.status == 401
    assert Jason.decode!(replay_resp.resp_body)["error"] == "sign_count_replay"

    # Stored credential sign_count remains 5
    stored = Repo.get!(HostedPasskeyCredential, cred_id)
    assert stored.sign_count == 5
  end

  test "unverified direct email login/register is blocked (403) to prevent account takeover" do
    reg =
      post_json("/api/v3/auth/register", %{
        "handle" => "victim_user",
        "auth_method" => "email",
        "auth_subject" => "victim@example.com",
        "client_type" => "web"
      })

    assert reg.status == 403
    assert Jason.decode!(reg.resp_body)["error"] == "unverified_direct_auth_disabled"

    login =
      post_json("/api/v3/auth/login", %{
        "auth_method" => "email",
        "auth_subject" => "victim@example.com",
        "client_type" => "web"
      })

    assert login.status == 403
    assert Jason.decode!(login.resp_body)["error"] == "unverified_direct_auth_disabled"
  end

  test "Email OTP fails closed without mailer and requires real 6-digit code ownership proof" do
    # 1. Fail closed when no mailer is configured
    Application.delete_env(:ansible_relay, :v3_email_otp_sender)

    unconf =
      post_json("/api/v3/auth/email/start", %{
        "purpose" => "register",
        "handle" => "otp_alice",
        "email" => "otp_alice@example.com"
      })

    assert unconf.status == 503
    assert Jason.decode!(unconf.resp_body)["error"] == "email_otp_unconfigured"

    # 2. With a real delivery callback, OTP proves inbox ownership
    test_pid = self()

    Application.put_env(:ansible_relay, :v3_email_otp_sender, fn email, code, purpose ->
      send(test_pid, {:sent_otp, email, code, purpose})
      :ok
    end)

    on_exit(fn -> Application.delete_env(:ansible_relay, :v3_email_otp_sender) end)

    start_resp =
      post_json("/api/v3/auth/email/start", %{
        "purpose" => "register",
        "handle" => "otp_alice",
        "email" => "OTP_Alice@Example.com"
      })

    assert start_resp.status == 201
    challenge_id = Jason.decode!(start_resp.resp_body)["challenge_id"]
    assert_received {:sent_otp, "otp_alice@example.com", code, "register"}

    # Plaintext email is NOT stored on challenge row
    row = Repo.get!(AnsibleRelay.Db.HostedEmailChallenge, challenge_id)
    refute String.contains?(row.email_hmac, "otp_alice")

    # Wrong code is rejected (401)
    bad =
      post_json("/api/v3/auth/email/verify", %{
        "challenge_id" => challenge_id,
        "email" => "otp_alice@example.com",
        "code" => "000000",
        "purpose" => "register",
        "client_type" => "web"
      })

    assert bad.status == 401
    assert Jason.decode!(bad.resp_body)["error"] == "invalid_code"

    # Correct code registers and sets httpOnly cookie
    ok =
      post_json("/api/v3/auth/email/verify", %{
        "challenge_id" => challenge_id,
        "email" => "otp_alice@example.com",
        "code" => code,
        "purpose" => "register",
        "client_type" => "web"
      })

    assert ok.status == 201
    assert Jason.decode!(ok.resp_body)["account"]["handle"] == "otp_alice"
    assert ok.resp_cookies["elix_session"].http_only == true

    # Replay of same challenge fails (401)
    replay =
      post_json("/api/v3/auth/email/verify", %{
        "challenge_id" => challenge_id,
        "email" => "otp_alice@example.com",
        "code" => code,
        "purpose" => "register",
        "client_type" => "web"
      })

    assert replay.status == 401
    assert Jason.decode!(replay.resp_body)["error"] == "consumed_challenge"
  end
end
