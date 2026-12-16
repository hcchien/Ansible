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
end
