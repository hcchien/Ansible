defmodule AnsibleRelay.CommunitySessionTest do
  use ExUnit.Case, async: false
  alias AnsibleRelay.{HostedCustody, ClientIntegrity, CommunitySession, Repo}

  defmodule Stub do
    def verify(%{"platform" => platform}, %{action: action}, _) do
      {:ok,
       %{platform: platform, action: action, verdict: "APP_ATTEST_VERIFIED", key_id: "excluded"}}
    end
  end

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    saved = Application.fetch_env(:ansible_relay, :client_integrity)

    on_exit(fn ->
      case saved do
        {:ok, v} -> Application.put_env(:ansible_relay, :client_integrity, v)
        :error -> Application.delete_env(:ansible_relay, :client_integrity)
      end
    end)

    Application.put_env(:ansible_relay, :client_integrity,
      enabled: true,
      verifiers: %{"ios_app_attest" => Stub}
    )

    id = System.unique_integer([:positive])

    {:ok, a} =
      HostedCustody.register(%{
        handle: "cv_#{id}",
        auth_method: "email",
        auth_subject: "cv-#{id}@example.test"
      })

    {:ok, s} = HostedCustody.create_session(a, "ios", "ios_app_attest")
    %{token: s.token, did: a.did}
  end

  defp proof(action) do
    {:ok, c} = ClientIntegrity.issue_challenge("ios_app_attest", action)
    %{"platform" => "ios_app_attest", "challenge_id" => c.challenge_id}
  end

  test "requires an active matching session and fresh purpose-bound integrity", %{
    token: token,
    did: did
  } do
    assert {:error, _} = CommunitySession.check(token, proof("auth_login"))
    assert {:error, _} = CommunitySession.check(token, %{"platform" => "web_recaptcha"})
    p = proof("community_exchange")
    assert {:ok, claims} = CommunitySession.check(token, p)
    assert claims == %{did: did, platform: "ios"}
    assert {:error, _} = CommunitySession.check(token, p)
    HostedCustody.revoke_session(token)
    assert {:error, _} = CommunitySession.check(token, proof("community_exchange"))
  end

  test "configuration bypass is not an exchange verdict", %{token: token} do
    Application.put_env(:ansible_relay, :client_integrity, enabled: false)
    assert {:error, _} = CommunitySession.check(token, proof("community_exchange"))
  end

  test "V3 authorization binds only an opaque commitment to a fresh iOS session", %{
    token: token,
    did: did
  } do
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:ansible_relay, :community_authorization_key, Base.encode16(key))
    on_exit(fn -> Application.delete_env(:ansible_relay, :community_authorization_key) end)
    commitment = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
    params = %{"commitment" => commitment, "client_integrity" => proof("community_exchange")}

    call = fn args ->
      Plug.Test.conn(:post, "/api/v3/auth/community-authorization", Jason.encode!(args))
      |> Plug.Conn.put_req_header("content-type", "application/json")
      |> Plug.Conn.put_req_header("authorization", "Bearer " <> token)
      |> AnsibleRelay.Web.Router.call(AnsibleRelay.Web.Router.init([]))
    end

    assert call.(Map.put(params, "commitment", "bad")).status == 403
    r = call.(params)
    assert r.status == 200
    assert ["private, no-store"] == Plug.Conn.get_resp_header(r, "cache-control")
    [data, signature] = String.split(Jason.decode!(r.resp_body)["authorization"], ".")
    raw = Base.url_decode64!(data, padding: false)
    assert :crypto.mac(:hmac, :sha256, key, raw) == Base.url_decode64!(signature, padding: false)
    assert ["elix:cv:authorization:v1", ^did, "ios", ^commitment, _, expires] = Jason.decode!(raw)
    assert expires > System.system_time(:second)
    assert call.(params).status == 403
  end

  test "private single account lookup requires a fresh issuer MAC", %{did: did} do
    key = :crypto.strong_rand_bytes(32)
    previous = System.get_env("K_SERVICE")
    old_flag = System.get_env("ELIX_CV_PRODUCTION")
    System.delete_env("ELIX_CV_PRODUCTION")

    on_exit(fn ->
      if old_flag,
        do: System.put_env("ELIX_CV_PRODUCTION", old_flag),
        else: System.delete_env("ELIX_CV_PRODUCTION")
    end)

    on_exit(fn ->
      if previous, do: System.put_env("K_SERVICE", previous), else: System.delete_env("K_SERVICE")
      Application.delete_env(:ansible_relay, :community_authorization_key)
    end)

    Application.put_env(:ansible_relay, :community_authorization_key, Base.encode16(key))
    System.put_env("K_SERVICE", "ansible-relay-dev")

    call = fn ts, secret ->
      raw = Jason.encode!(["elix:cv:account:v1", did, ts, "nonce"])
      mac = :crypto.mac(:hmac, :sha256, secret, raw)

      token =
        Base.url_encode64(raw, padding: false) <> "." <> Base.url_encode64(mac, padding: false)

      Plug.Test.conn(:post, "/api/v3/auth/community-status")
      |> Plug.Conn.put_req_header("authorization", "Bearer " <> token)
      |> AnsibleRelay.Web.Router.call(AnsibleRelay.Web.Router.init([]))
    end

    now = System.system_time(:second)
    assert call.(now - 60, key).status == 403
    assert call.(now, "wrong").status == 403

    assert %{"hosted" => true, "passport" => false, "nonce" => "nonce"} =
             Jason.decode!(call.(now, key).resp_body)

    assert {:ok, _} =
             AnsibleRelay.HostedQualifications.grant(did, "passport_nfc", 2,
               expires_at: DateTime.add(DateTime.utc_now(), 3600)
             )

    assert %{"tier" => 2, "passport" => true, "status" => "active"} =
             Jason.decode!(call.(now, key).resp_body)

    System.put_env("K_SERVICE", "ansible-relay-prod")
    assert call.(now, key).status == 403
    System.put_env("ELIX_CV_PRODUCTION", "true")
    assert call.(now, key).status == 200
    assert call.(now, "wrong").status == 403
    System.put_env("K_SERVICE", "other")
    assert call.(now, key).status == 403
  end
end
