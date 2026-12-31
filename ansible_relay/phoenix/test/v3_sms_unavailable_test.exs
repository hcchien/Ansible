defmodule AnsibleRelay.Web.V3SMSUnavailableTest do
  use ExUnit.Case, async: false
  use Plug.Test

  alias AnsibleRelay.Repo
  alias AnsibleRelay.ClientIntegrity.ChallengeStore
  alias AnsibleRelay.Web.Router

  @router_opts Router.init([])

  setup do
    Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual)
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    ChallengeStore.reset()

    orig =
      for k <- [:client_integrity, :verification_service, :allow_unverified_hosted_auth],
          into: %{},
          do: {k, Application.fetch_env(:ansible_relay, k)}

    Application.put_env(:ansible_relay, :allow_unverified_hosted_auth, true)

    Application.put_env(:ansible_relay, :client_integrity,
      enabled: true,
      web_recaptcha: AnsibleRelay.RecaptchaFixture.config("ok")
    )

    on_exit(fn ->
      Enum.each(orig, fn
        {k, {:ok, v}} -> Application.put_env(:ansible_relay, k, v)
        {k, :error} -> Application.delete_env(:ansible_relay, k)
      end)
    end)

    registered =
      post_json("/api/v3/auth/register", %{
        "handle" => "sms_b8_user",
        "auth_method" => "passkey",
        "auth_subject" => "sub-sms-b8",
        "client_type" => "ios",
        "client_integrity" => integrity()
      })

    assert registered.status == 201
    body = Jason.decode!(registered.resp_body)

    %{
      did: body["account"]["did"],
      auth: [{"authorization", "Bearer " <> body["session"]["session_token"]}]
    }
  end

  defp integrity, do: %{"platform" => "web_recaptcha", "token" => "ok"}

  defp post_json(path, body, headers \\ []) do
    conn =
      conn(:post, path, Jason.encode!(body))
      |> put_req_header("content-type", "application/json")

    Enum.reduce(headers, conn, fn {k, v}, acc -> put_req_header(acc, k, v) end)
    |> Router.call(@router_opts)
  end

  defp start(auth, body \\ nil) do
    post_json(
      "/api/v3/verify/sms/start",
      body || %{"phone" => "+886912345678", "client_integrity" => integrity()},
      auth
    )
  end

  defp complete(auth) do
    post_json(
      "/api/v3/verify/sms/complete",
      %{"challenge_id" => "sms_ch_1", "code" => "123456"},
      auth
    )
  end

  defp assert_unavailable(conn) do
    assert conn.status == 503
    assert Jason.decode!(conn.resp_body) == %{"error" => "sms_unavailable"}
  end

  test "maps Issuer sms_unavailable to 503 for start and complete", %{did: did, auth: auth} do
    parent = self()

    Application.put_env(:ansible_relay, :verification_service,
      adapter: fn path, _payload ->
        send(parent, {:issuer_called, path})
        {:error, 503, %{"error" => "sms_unavailable", "detail" => "internal detail"}}
      end
    )

    assert_unavailable(start(auth))
    assert_received {:issuer_called, "/api/v3/verify/sms/start"}

    assert_unavailable(complete(auth))
    assert_received {:issuer_called, "/api/v3/verify/sms/complete"}

    assert (Repo.get_by!(AnsibleRelay.Db.HostedAccount, did: did)
            |> AnsibleRelay.HostedQualifications.effective()).trust_tier == 0
  end

  test "Relay short-circuits both endpoints when SMS is disabled", %{did: did, auth: auth} do
    parent = self()

    Application.put_env(:ansible_relay, :verification_service,
      sms_enabled: false,
      adapter: fn path, _payload ->
        send(parent, {:issuer_called, path})
        {:ok, %{}}
      end
    )

    assert_unavailable(start(auth))
    assert_unavailable(start(auth, %{"phone" => "+886912345678"}))
    assert_unavailable(complete(auth))
    refute_received {:issuer_called, _}

    assert start([]).status == 401
    assert complete([]).status == 401

    assert (Repo.get_by!(AnsibleRelay.Db.HostedAccount, did: did)
            |> AnsibleRelay.HostedQualifications.effective()).trust_tier == 0
  end

  test "preserves other Issuer errors and development mock responses", %{auth: auth} do
    Application.put_env(:ansible_relay, :verification_service,
      adapter: fn
        "/api/v3/verify/sms/start", _ ->
          {:ok, %{"challenge_id" => "sms_ch_1", "debug_code" => "123456"}}

        "/api/v3/verify/sms/complete", _ ->
          {:error, 401, %{"error" => "sms_code_mismatch"}}
      end
    )

    s = start(auth)
    assert s.status == 201
    assert Jason.decode!(s.resp_body)["debug_code"] == "123456"

    c = complete(auth)
    assert c.status == 401
    assert Jason.decode!(c.resp_body) == %{"error" => "sms_code_mismatch"}

    Application.put_env(:ansible_relay, :verification_service,
      adapter: fn _, _ -> {:error, 503, %{"error" => "verification_service_unconfigured"}} end
    )

    unavailable = complete(auth)
    assert unavailable.status == 503

    assert Jason.decode!(unavailable.resp_body) == %{
             "error" => "verification_service_unconfigured"
           }
  end
end
