defmodule AnsibleRelay.ClientIntegrityTest do
  use ExUnit.Case, async: false
  use Plug.Test

  alias AnsibleRelay.ClientIntegrity
  alias AnsibleRelay.ClientIntegrity.ChallengeStore
  alias AnsibleRelay.Web.Router

  @router_opts Router.init([])

  setup do
    ChallengeStore.reset()
    original_cfg = Application.get_env(:ansible_relay, :client_integrity)

    on_exit(fn ->
      Application.put_env(:ansible_relay, :client_integrity, original_cfg)
    end)

    :ok
  end

  defp post_json(path, body) do
    conn(:post, path, Jason.encode!(body))
    |> put_req_header("content-type", "application/json")
    |> Router.call(@router_opts)
  end

  defp build_app_attest_cbor(app_id, raw_key_id, opts \\ []) do
    rp_id_hash = :crypto.hash(:sha256, app_id)
    flags = <<0x40>>
    sign_count = <<Keyword.get(opts, :sign_count, 0)::unsigned-big-32>>
    aaguid = Keyword.get(opts, :aaguid, <<"appattest", 0, 0, 0, 0, 0, 0, 0>>)
    cred_len = <<byte_size(raw_key_id)::unsigned-big-16>>
    auth_data = rp_id_hash <> flags <> sign_count <> aaguid <> cred_len <> raw_key_id

    cbor_map = %{
      "fmt" => Keyword.get(opts, :fmt, "apple-appattest"),
      "attStmt" => %{"x5c" => [%CBOR.Tag{tag: :bytes, value: <<"dummy-cert">>}]},
      "authData" => %CBOR.Tag{tag: :bytes, value: auth_data}
    }

    cbor_map |> CBOR.encode() |> Base.encode64()
  end

  test "POST /api/v1/integrity/challenges issues single-use challenge and rejects invalid inputs" do
    conn =
      post_json("/api/v1/integrity/challenges", %{
        "platform" => "ios_app_attest",
        "action" => "auth_register"
      })

    assert conn.status == 201
    body = Jason.decode!(conn.resp_body)
    assert String.starts_with?(body["challenge_id"], "ic_")
    assert is_binary(body["nonce"]) and byte_size(body["nonce"]) >= 32
    assert body["platform"] == "ios_app_attest"
    assert body["action"] == "auth_register"

    bad =
      post_json("/api/v1/integrity/challenges", %{
        "platform" => "unknown_platform",
        "action" => "auth_register"
      })

    assert bad.status == 422
    assert Jason.decode!(bad.resp_body)["error"] == "unsupported_integrity_platform"
  end

  test "Apple App Attest verifies valid attestation and prevents challenge replay" do
    app_id = "TEAM123456.com.reviz.elix"
    raw_key_id = :crypto.strong_rand_bytes(32)
    key_id = Base.encode64(raw_key_id)

    Application.put_env(:ansible_relay, :client_integrity,
      enabled: true,
      ios_app_attest: [
        app_id: app_id,
        skip_x509_checks_in_test: true
      ]
    )

    {:ok, challenge} = ClientIntegrity.issue_challenge("ios_app_attest", "auth_register")
    attestation_b64 = build_app_attest_cbor(app_id, raw_key_id)

    proof = %{
      "platform" => "ios_app_attest",
      "challenge_id" => challenge.challenge_id,
      "key_id" => key_id,
      "attestation_object" => attestation_b64
    }

    assert {:ok, result} = ClientIntegrity.verify(proof, "auth_register")
    assert result.platform == "ios_app_attest"
    assert result.verdict == "APP_ATTEST_VERIFIED"
    assert result.key_id == key_id

    # Replaying the exact same challenge must fail closed.
    assert {:error, 403, err} = ClientIntegrity.verify(proof, "auth_register")
    assert err.reason_code == "integrity_challenge_replayed"
    assert err.fallback_hint == "web_turnstile_available"
  end

  test "Apple App Attest rejects mismatched app_id and non-zero counter" do
    app_id = "TEAM123456.com.reviz.elix"
    raw_key_id = :crypto.strong_rand_bytes(32)
    key_id = Base.encode64(raw_key_id)

    Application.put_env(:ansible_relay, :client_integrity,
      enabled: true,
      ios_app_attest: [
        app_id: app_id,
        skip_x509_checks_in_test: true
      ]
    )

    {:ok, c1} = ClientIntegrity.issue_challenge("ios_app_attest", "auth_login")

    bad_app_proof = %{
      "platform" => "ios_app_attest",
      "challenge_id" => c1.challenge_id,
      "key_id" => key_id,
      "attestation_object" => build_app_attest_cbor("OTHER.com.fake.app", raw_key_id)
    }

    assert {:error, 403, err1} = ClientIntegrity.verify(bad_app_proof, "auth_login")
    assert err1.reason_code == "app_attest_app_id_mismatch"

    {:ok, c2} = ClientIntegrity.issue_challenge("ios_app_attest", "auth_login")

    bad_counter_proof = %{
      "platform" => "ios_app_attest",
      "challenge_id" => c2.challenge_id,
      "key_id" => key_id,
      "attestation_object" => build_app_attest_cbor(app_id, raw_key_id, sign_count: 5)
    }

    assert {:error, 403, err2} = ClientIntegrity.verify(bad_counter_proof, "auth_login")
    assert err2.reason_code == "app_attest_invalid_counter"
  end

  test "Google Play Integrity enforces MEETS_DEVICE_INTEGRITY, cert digest, and nonce" do
    pkg = "io.trisaura.ansible_node"
    cert_digest = "release-sha256-digest-abc"

    {:ok, challenge} = ClientIntegrity.issue_challenge("android_play_integrity", "auth_register")

    decoder = fn ^pkg, "good-token" ->
      {:ok,
       %{
         "requestDetails" => %{
           "requestPackageName" => pkg,
           "nonce" => challenge.nonce
         },
         "appIntegrity" => %{
           "appRecognitionVerdict" => "PLAY_RECOGNIZED",
           "packageName" => pkg,
           "certificateSha256Digest" => [cert_digest]
         },
         "deviceIntegrity" => %{
           "deviceRecognitionVerdict" => ["MEETS_DEVICE_INTEGRITY"]
         }
       }}
    end

    Application.put_env(:ansible_relay, :client_integrity,
      enabled: true,
      android_play_integrity: [
        package_name: pkg,
        allowed_cert_digests: [cert_digest],
        token_decoder: decoder
      ]
    )

    assert {:ok, res} =
             ClientIntegrity.verify(
               %{
                 "platform" => "android_play_integrity",
                 "challenge_id" => challenge.challenge_id,
                 "integrity_token" => "good-token"
               },
               "auth_register"
             )

    assert res.verdict == "MEETS_DEVICE_INTEGRITY"
    assert res.package_name == pkg

    # Emulator / rooted device failing MEETS_DEVICE_INTEGRITY is rejected with fallback hint.
    {:ok, c2} = ClientIntegrity.issue_challenge("android_play_integrity", "auth_register")

    weak_decoder = fn ^pkg, "emulator-token" ->
      {:ok,
       %{
         "requestDetails" => %{
           "requestPackageName" => pkg,
           "nonce" => c2.nonce
         },
         "appIntegrity" => %{
           "appRecognitionVerdict" => "PLAY_RECOGNIZED",
           "packageName" => pkg,
           "certificateSha256Digest" => [cert_digest]
         },
         "deviceIntegrity" => %{
           "deviceRecognitionVerdict" => ["MEETS_BASIC_INTEGRITY"]
         }
       }}
    end

    Application.put_env(:ansible_relay, :client_integrity,
      enabled: true,
      android_play_integrity: [
        package_name: pkg,
        allowed_cert_digests: [cert_digest],
        token_decoder: weak_decoder
      ]
    )

    assert {:error, 403, err} =
             ClientIntegrity.verify(
               %{
                 "platform" => "android_play_integrity",
                 "challenge_id" => c2.challenge_id,
                 "integrity_token" => "emulator-token"
               },
               "auth_register"
             )

    assert err.reason_code == "play_integrity_device_failed"
    assert err.fallback_hint == "web_turnstile_available"
  end

  test "Cloudflare Turnstile verifies token, hostname, and action" do
    http_client = fn _url, payload ->
      case payload["response"] do
        "valid-turnstile" ->
          {:ok,
           %{
             "success" => true,
             "hostname" => "forum.elix.cool",
             "action" => "auth_register"
           }}

        "wrong-host" ->
          {:ok,
           %{
             "success" => true,
             "hostname" => "evil.example.com",
             "action" => "auth_register"
           }}

        _ ->
          {:ok, %{"success" => false, "error-codes" => ["invalid-input-response"]}}
      end
    end

    Application.put_env(:ansible_relay, :client_integrity,
      enabled: true,
      web_turnstile: [
        secret_key: "test-turnstile-secret",
        allowed_hostnames: ["forum.elix.cool"],
        http_client: http_client
      ]
    )

    assert {:ok, res} =
             ClientIntegrity.verify(
               %{"platform" => "web_turnstile", "token" => "valid-turnstile"},
               "auth_register"
             )

    assert res.verdict == "TURNSTILE_PASSED"
    assert res.hostname == "forum.elix.cool"

    assert {:error, 403, host_err} =
             ClientIntegrity.verify(
               %{"platform" => "web_turnstile", "token" => "wrong-host"},
               "auth_register"
             )

    assert host_err.reason_code == "turnstile_hostname_mismatch"

    assert {:error, 403, fail_err} =
             ClientIntegrity.verify(
               %{"platform" => "web_turnstile", "token" => "bad-token"},
               "auth_register"
             )

    assert fail_err.reason_code == "turnstile_verification_failed"
  end
end
