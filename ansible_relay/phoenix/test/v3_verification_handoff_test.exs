defmodule AnsibleRelay.Web.V3VerificationHandoffTest do
  use ExUnit.Case, async: false
  use Plug.Test

  alias AnsibleRelay.{DidAccountCache, HostedCustody, Repo}
  alias AnsibleRelay.ClientIntegrity.ChallengeStore
  alias AnsibleRelay.Web.Router

  @router_opts Router.init([])

  setup do
    Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual)
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})

    ChallengeStore.reset()
    orig_integrity = Application.get_env(:ansible_relay, :client_integrity)
    orig_verify = Application.get_env(:ansible_relay, :verification_service)
    orig_unverified = Application.get_env(:ansible_relay, :allow_unverified_hosted_auth)
    Application.put_env(:ansible_relay, :allow_unverified_hosted_auth, true)

    Application.put_env(:ansible_relay, :client_integrity,
      enabled: true,
      web_recaptcha: AnsibleRelay.RecaptchaFixture.config("ok")
    )

    on_exit(fn ->
      Application.put_env(:ansible_relay, :client_integrity, orig_integrity)
      Application.put_env(:ansible_relay, :verification_service, orig_verify)
      Application.put_env(:ansible_relay, :allow_unverified_hosted_auth, orig_unverified || false)
    end)

    :ok
  end

  defp post_json(path, body, headers \\ []) do
    conn =
      conn(:post, path, Jason.encode!(body))
      |> put_req_header("content-type", "application/json")

    Enum.reduce(headers, conn, fn {k, v}, acc -> put_req_header(acc, k, v) end)
    |> Router.call(@router_opts)
  end

  defp get_json(path, headers \\ []) do
    conn = conn(:get, path)

    Enum.reduce(headers, conn, fn {k, v}, acc -> put_req_header(acc, k, v) end)
    |> Router.call(@router_opts)
  end

  defp register_user(handle, subject) do
    conn =
      post_json("/api/v3/auth/register", %{
        "handle" => handle,
        "auth_method" => "passkey",
        "auth_subject" => subject,
        "client_type" => "ios",
        "client_integrity" => %{"platform" => "web_recaptcha", "token" => "ok"}
      })

    assert conn.status == 201
    body = Jason.decode!(conn.resp_body)
    {body["account"]["did"], body["session"]["session_token"]}
  end

  test "Lv.1 SMS OTP flow blocks VoIP and upgrades account to Lv.1" do
    {did, token} = register_user("sms_user", "sub-sms-1")
    auth = [{"authorization", "Bearer #{token}"}]

    Application.put_env(:ansible_relay, :verification_service,
      adapter: fn
        "/api/v3/verify/sms/start", %{phone: "+886701234567"} ->
          {:error, 403, %{"error" => "voip_carrier_blocked"}}

        "/api/v3/verify/sms/start", %{account_id: ^did, phone: "+886912345678"} ->
          {:ok, %{"challenge_id" => "sms_ch_1", "expires_at" => "2026-12-09T13:00:00Z"}}

        "/api/v3/verify/sms/complete", %{challenge_id: "sms_ch_1", code: "123456"} ->
          {:ok,
           %{
             "verified" => true,
             "source" => "sms_otp",
             "trust_tier" => 1,
             "account_id" => did,
             "transferred" => false
           }}
      end
    )

    voip =
      post_json(
        "/api/v3/verify/sms/start",
        %{
          "phone" => "+886701234567",
          "client_integrity" => %{"platform" => "web_recaptcha", "token" => "ok"}
        },
        auth
      )

    assert voip.status == 403
    assert Jason.decode!(voip.resp_body)["error"] == "voip_carrier_blocked"

    start =
      post_json(
        "/api/v3/verify/sms/start",
        %{
          "phone" => "+886912345678",
          "client_integrity" => %{"platform" => "web_recaptcha", "token" => "ok"}
        },
        auth
      )

    assert start.status == 201
    assert Jason.decode!(start.resp_body)["challenge_id"] == "sms_ch_1"

    done =
      post_json(
        "/api/v3/verify/sms/complete",
        %{"challenge_id" => "sms_ch_1", "code" => "123456"},
        auth
      )

    assert done.status == 200
    body = Jason.decode!(done.resp_body)
    assert body["verified"] == true
    assert body["account"]["trust_tier"] == 1
    assert DidAccountCache.reputation_tier(did) == "sms_verified"
  end

  test "retired passport routes cannot transfer existing qualifications" do
    {old_did, old_token} = register_user("old_human", "sub-old")
    {:ok, _} = HostedCustody.set_trust_tier(old_did, 2)
    assert DidAccountCache.reputation_tier(old_did) == "verified_human"

    {new_did, new_token} = register_user("new_human", "sub-new")
    auth = [{"authorization", "Bearer #{new_token}"}]

    # The already-verified account creates the Lv.2 board.
    board_conn =
      post_json(
        "/api/v3/boards",
        %{
          "title" => "台灣政治專區",
          "description" => "需 Lv.2 強驗證真人",
          "min_post_tier" => 2,
          "client_integrity" => %{"platform" => "web_recaptcha", "token" => "ok"}
        },
        [{"authorization", "Bearer #{old_token}"}]
      )

    assert board_conn.status == 201
    board_id = Jason.decode!(board_conn.resp_body)["board"]["hosted_board_id"]

    for action <- ["complete", "challenge"] do
      response = post_json("/api/v3/verify/passport/#{action}", %{}, auth)
      assert response.status in [404, 410]
    end
    assert DidAccountCache.reputation_tier(old_did) == "verified_human"
    refute DidAccountCache.reputation_tier(new_did) == "verified_human"
    auth = [{"authorization", "Bearer #{old_token}"}]

    assert Jason.decode!(get_json("/api/v1/board-feed?board_id=#{board_id}").resp_body)["items"] ==
             []

    assert post_json(
             "/api/v3/content",
             %{
               "entity_type" => "thread",
               "entity_id" => "confirmed",
               "payload" => %{"boardId" => board_id, "title" => "預算案討論", "content" => "原頁確認"}
             },
             auth
           ).status == 201

    feed = get_json("/api/v1/board-feed?board_id=#{board_id}&min_trust_tier=2")
    assert feed.status == 200
    items = Jason.decode!(feed.resp_body)["items"]
    assert Enum.any?(items, &(&1["payload"]["title"] == "預算案討論" and &1["trust_tier"] == 2))
  end

  test "OAuth cannot grant attributes; existing valid qualifications still work" do
    {did, token} = register_user("v31_attr_user", "v31-attr-subject")
    auth = [{"authorization", "Bearer " <> token}]

    # 1. Start + Complete Google OAuth Lv.1
    Application.put_env(:ansible_relay, :verification_service,
      adapter: fn
        "/api/v3/verify/oauth/start", %{provider: "google", account_id: ^did} ->
          {:ok,
           %{
             "provider" => "google",
             "state" => "st_google_1",
             "authorize_url" => "https://accounts.google.com/o/oauth2/v2/auth?state=st_google_1",
             "expires_at" => "2026-12-09T15:00:00Z"
           }}

        "/api/v3/verify/oauth/complete",
        %{provider: "google", account_id: ^did, code: "auth-code-1"} ->
          {:ok,
           %{
             "verified" => true,
             "source" => "oauth_google",
             "trust_tier" => 1,
             "account_id" => did,
             "transferred" => false,
             "cooldown_until" => "2027-01-08T15:00:00Z"
           }}

      end
    )

    oauth_start =
      post_json(
        "/api/v3/verify/oauth/start",
        %{
          "provider" => "google",
          "redirect_uri" => "https://elix.cool/oauth/callback",
          "client_integrity" => %{"platform" => "web_recaptcha", "token" => "ok"}
        },
        auth
      )

    assert oauth_start.status == 201
    assert Jason.decode!(oauth_start.resp_body)["state"] == "st_google_1"

    oauth_complete =
      post_json(
        "/api/v3/verify/oauth/complete",
        %{
          "provider" => "google",
          "code" => "auth-code-1",
          "state" => "st_google_1",
          "redirect_uri" => "https://elix.cool/oauth/callback"
        },
        auth
      )

    assert oauth_complete.status == 200
    oc_body = Jason.decode!(oauth_complete.resp_body)
    assert oc_body["source"] == "oauth_google"
    assert oc_body["account"]["trust_tier"] == 1
    assert oc_body["account"]["verified_attributes"] == []

    # 2. A verified owner creates the attribute-gated board.
    {owner_did, owner_token} = register_user("attr_board_owner", "sub-attr-owner")
    {:ok, _} = HostedCustody.set_trust_tier(owner_did, 2)

    board_resp =
      post_json(
        "/api/v3/boards",
        %{
          "title" => "台灣公民專區",
          "required_attributes" => ["twn_citizen"],
          "client_integrity" => %{"platform" => "web_recaptcha", "token" => "ok"}
        },
        [{"authorization", "Bearer #{owner_token}"}]
      )

    assert board_resp.status == 201
    b_body = Jason.decode!(board_resp.resp_body)
    board_id = b_body["board"]["hosted_board_id"]
    assert b_body["min_trust_tier"] == 2
    assert b_body["required_attributes"] == ["twn_citizen"]

    # 3. Promote to Lv.2 WITHOUT twn_citizen -> blocked by posting_requires_attributes!
    {:ok, _} = HostedCustody.set_trust_tier(did, 2, verified_attributes: ["age_18_plus"])

    blocked =
      post_json(
        "/api/v3/ops",
        %{
          "entity_type" => "thread",
          "op_type" => "insert",
          "payload" => %{"boardId" => board_id, "title" => "No TWN", "content" => "Blocked"}
        },
        auth
      )

    assert blocked.status == 403
    blk_body = Jason.decode!(blocked.resp_body)
    assert blk_body["error"] == "posting_requires_attributes"
    assert blk_body["missing_attributes"] == ["twn_citizen"]

    # Simulate a valid qualification granted before the cutover.
    {:ok, _} = AnsibleRelay.HostedQualifications.grant(did, "passport_nfc", 2,
      verified_attributes: ["twn_citizen", "age_18_plus"])

    # 5. Now posting on twn_citizen board succeeds!
    allowed =
      post_json(
        "/api/v3/ops",
        %{
          "entity_type" => "thread",
          "op_type" => "insert",
          "payload" => %{"boardId" => board_id, "title" => "Hello TWN", "content" => "Verified!"}
        },
        auth
      )

    assert allowed.status == 202

    # 6. Downgrading to Lv.0 clears verified_attributes automatically!
    {:ok, downgraded_acc} = HostedCustody.set_trust_tier(did, 0)
    assert downgraded_acc.verified_attributes == []
  end
end
