defmodule AnsibleRelay.Web.V3VerificationHandoffTest do
  use ExUnit.Case, async: false
  use Plug.Test

  alias AnsibleRelay.{DidAccountCache, HostedCustody, Repo}
  alias AnsibleRelay.ClientIntegrity.ChallengeStore
  alias AnsibleRelay.Db.StagedDraft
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
      web_turnstile: [
        secret_key: "test-secret",
        allowed_hostnames: ["forum.elix.cool"],
        http_client: fn _url, payload ->
          if payload["response"] == "ok",
            do: {:ok, %{"success" => true, "hostname" => "forum.elix.cool"}},
            else: {:ok, %{"success" => false}}
        end
      ]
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
        "client_integrity" => %{"platform" => "web_turnstile", "token" => "ok"}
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
          "client_integrity" => %{"platform" => "web_turnstile", "token" => "ok"}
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
          "client_integrity" => %{"platform" => "web_turnstile", "token" => "ok"}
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

  test "Cross-device QR draft handoff auto-publishes after Lv.2 Passport NFC, wipes staged payload, and invalidates the old account's transferred qualification" do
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
          "client_integrity" => %{"platform" => "web_turnstile", "token" => "ok"}
        },
        [{"authorization", "Bearer #{old_token}"}]
      )

    assert board_conn.status == 201
    board_id = Jason.decode!(board_conn.resp_body)["board"]["hosted_board_id"]

    # Staging without disclosure fails closed
    no_disc =
      post_json(
        "/api/v3/drafts/handoff",
        %{
          "board_id" => board_id,
          "entity_type" => "thread",
          "required_tier" => 2,
          "payload" => %{"title" => "預算案討論", "content" => "桌面撰寫的草稿"}
        },
        auth
      )

    assert no_disc.status == 422
    assert Jason.decode!(no_disc.resp_body)["error"] == "staging_disclosure_required"

    # Private draft fails closed
    priv =
      post_json(
        "/api/v3/drafts/handoff",
        %{
          "staging_disclosed" => true,
          "board_id" => board_id,
          "entity_type" => "thread",
          "required_tier" => 2,
          "payload" => %{"visibility" => "private", "content" => "nope"}
        },
        auth
      )

    assert priv.status == 422

    # Disclosed public draft stages cleanly and returns QR payload
    staged =
      post_json(
        "/api/v3/drafts/handoff",
        %{
          "staging_disclosed" => true,
          "board_id" => board_id,
          "entity_type" => "thread",
          "required_tier" => 2,
          "payload" => %{"title" => "預算案討論", "content" => "掃碼手機 NFC 後自動發佈"}
        },
        auth
      )

    assert staged.status == 201
    staged_body = Jason.decode!(staged.resp_body)
    handoff_id = staged_body["handoff_id"]
    assert String.starts_with?(staged_body["qr_payload"], "elix://verify-handoff?")

    # Mock Verification Service returning Lv.2 transfer from old_did -> new_did
    Application.put_env(:ansible_relay, :verification_service,
      adapter: fn "/api/v3/verify/passport/complete", %{account_id: ^new_did} ->
        {:ok,
         %{
           "verified" => true,
           "source" => "passport_nfc",
           "trust_tier" => 2,
           "account_id" => new_did,
           "transferred" => true,
           "downgraded_account_id" => old_did,
           "cooldown_until" => "2027-03-09T12:00:00Z"
         }}
      end
    )

    # Mobile completes Lv.2 Passport NFC with handoff_id
    complete =
      post_json(
        "/api/v3/verify/passport/complete",
        %{
          "proof_envelope" => %{"zk_proof" => "valid-local-zkp"},
          "allow_transfer" => true,
          "handoff_id" => handoff_id,
          "client_integrity" => %{"platform" => "web_turnstile", "token" => "ok"}
        },
        auth
      )

    assert complete.status == 200
    c_body = Jason.decode!(complete.resp_body)
    assert c_body["account"]["trust_tier"] == 2
    assert c_body["transferred"] == true
    assert c_body["downgraded_account_id"] == old_did
    assert c_body["published_draft"]["entity_type"] == "thread"

    # Old account was atomically downgraded to Lv.0!
    assert DidAccountCache.reputation_tier(old_did) == "basic"

    # Staged draft payload was wiped immediately upon publish!
    persisted_draft = Repo.get!(StagedDraft, handoff_id)
    assert persisted_draft.status == "published"
    assert persisted_draft.payload == %{}

    # Auto-published thread is immediately visible on the board feed (0ms)!
    feed = get_json("/api/v1/board-feed?board_id=#{board_id}&min_trust_tier=2")
    assert feed.status == 200
    items = Jason.decode!(feed.resp_body)["items"]
    assert Enum.any?(items, &(&1["payload"]["title"] == "預算案討論" and &1["trust_tier"] == 2))
  end

  test "V3.1 OAuth Lv.1 upgrades account and Passport Lv.2 enforces verified_attributes & passes Silent Wallet VCs" do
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

        "/api/v3/verify/passport/complete", %{account_id: ^did} ->
          {:ok,
           %{
             "verified" => true,
             "source" => "passport_nfc",
             "trust_tier" => 2,
             "account_id" => did,
             "transferred" => false,
             "cooldown_until" => "2027-03-09T15:00:00Z",
             "verified_attributes" => ["twn_citizen", "age_18_plus"],
             "silent_credentials" => [
               %{
                 "type" => ["VerifiableCredential", "HumanityCredential"],
                 "credentialSubject" => %{"id" => did}
               },
               %{
                 "type" => ["VerifiableCredential", "NationalityCredential"],
                 "credentialSubject" => %{"id" => did, "nationality" => "TWN"}
               }
             ]
           }}
      end
    )

    oauth_start =
      post_json(
        "/api/v3/verify/oauth/start",
        %{
          "provider" => "google",
          "redirect_uri" => "https://elix.cool/oauth/callback",
          "client_integrity" => %{"platform" => "web_turnstile", "token" => "ok"}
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
          "client_integrity" => %{"platform" => "web_turnstile", "token" => "ok"}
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

    # 4. Complete Passport NFC verification -> persists verified_attributes AND passes silent_credentials!
    pass_resp =
      post_json(
        "/api/v3/verify/passport/complete",
        %{
          "proof_envelope" => %{"zk_proof" => "valid-twn-18"},
          "client_integrity" => %{"platform" => "web_turnstile", "token" => "ok"}
        },
        auth
      )

    assert pass_resp.status == 200
    p_body = Jason.decode!(pass_resp.resp_body)
    assert p_body["account"]["trust_tier"] == 2
    assert p_body["account"]["verified_attributes"] == ["age_18_plus", "twn_citizen"]
    assert length(p_body["silent_credentials"]) == 2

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
