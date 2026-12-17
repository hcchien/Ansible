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
end
