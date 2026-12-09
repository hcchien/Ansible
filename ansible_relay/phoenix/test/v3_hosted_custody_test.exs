defmodule AnsibleRelay.Web.V3HostedCustodyTest do
  use ExUnit.Case, async: false
  use Plug.Test

  alias AnsibleRelay.{DidAccountCache, HostedCustody, IdentityCache, OpStore, Repo}
  alias AnsibleRelay.ClientIntegrity.ChallengeStore
  alias AnsibleRelay.Db.DidAccount
  alias AnsibleRelay.Web.Router

  @router_opts Router.init([])

  setup do
    Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual)
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})

    ChallengeStore.reset()
    original_cfg = Application.get_env(:ansible_relay, :client_integrity)
    orig_unverified = Application.get_env(:ansible_relay, :allow_unverified_hosted_auth)
    Application.put_env(:ansible_relay, :allow_unverified_hosted_auth, true)

    Application.put_env(:ansible_relay, :client_integrity,
      enabled: true,
      web_turnstile: [
        secret_key: "test-turnstile-secret",
        allowed_hostnames: ["forum.elix.cool"],
        http_client: fn _url, payload ->
          if payload["response"] == "turnstile-ok" do
            {:ok, %{"success" => true, "hostname" => "forum.elix.cool"}}
          else
            {:ok, %{"success" => false, "error-codes" => ["invalid-input-response"]}}
          end
        end
      ]
    )

    on_exit(fn ->
      Application.put_env(:ansible_relay, :client_integrity, original_cfg)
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

  defp extract_cookie(conn, name) do
    case Map.get(conn.resp_cookies, name) do
      %{value: value} -> value
      _ -> nil
    end
  end

  test "Web register sets httpOnly cookie, omits bearer token, and rejects missing integrity proof" do
    # Missing integrity proof fails closed with 403 reason_code
    blocked =
      post_json("/api/v3/auth/register", %{
        "handle" => "v3webuser",
        "auth_method" => "passkey",
        "auth_subject" => "passkey-cred-001",
        "client_type" => "web"
      })

    assert blocked.status == 403
    assert Jason.decode!(blocked.resp_body)["reason_code"] == "integrity_proof_required"

    # Valid Turnstile proof succeeds and issues httpOnly cookie
    conn =
      post_json("/api/v3/auth/register", %{
        "handle" => "v3webuser",
        "auth_method" => "passkey",
        "auth_subject" => "passkey-cred-001",
        "client_type" => "web",
        "client_integrity" => %{"platform" => "web_turnstile", "token" => "turnstile-ok"}
      })

    assert conn.status == 201
    body = Jason.decode!(conn.resp_body)
    assert String.starts_with?(body["account"]["did"], "did:elix:z")
    assert body["account"]["handle"] == "v3webuser"
    assert body["account"]["custody_class"] == "hosted_custody"
    assert body["account"]["trust_tier"] == 0
    assert body["account"]["reputation_tier"] == "basic"
    refute Map.has_key?(body["session"], "session_token")

    cookie_val = extract_cookie(conn, "elix_session")
    assert is_binary(cookie_val) and String.starts_with?(cookie_val, "elix_v3_")

    # /api/v3/auth/me authenticates via cookie
    me_conn = get_json("/api/v3/auth/me", [{"cookie", "elix_session=#{cookie_val}"}])
    assert me_conn.status == 200
    me_body = Jason.decode!(me_conn.resp_body)
    assert me_body["account"]["did"] == body["account"]["did"]
    assert me_body["account"]["custody_class"] == "hosted_custody"

    # /api/v3/auth/logout revokes session immediately
    logout_conn =
      post_json("/api/v3/auth/logout", %{}, [{"cookie", "elix_session=#{cookie_val}"}])

    assert logout_conn.status == 200

    after_logout = get_json("/api/v3/auth/me", [{"cookie", "elix_session=#{cookie_val}"}])
    assert after_logout.status == 401
  end

  test "Non-downgrade guard blocks registering hosted_custody over an existing self_custody handle" do
    now = DateTime.utc_now()
    {pub, _priv} = :crypto.generate_key(:eddsa, :ed25519)

    %DidAccount{}
    |> DidAccount.changeset(%{
      did: "did:elix:zexistingSelfCustody123456",
      public_key_hex: Base.encode16(pub, case: :lower),
      signing_algorithm: "ed25519",
      key_version: 1,
      handle: "sovereign_user",
      registered_at: now,
      expires_at: DateTime.add(now, 86_400, :second)
    })
    |> Repo.insert!()

    conn =
      post_json("/api/v3/auth/register", %{
        "handle" => "sovereign_user",
        "auth_method" => "email",
        "auth_subject" => "alice@example.com",
        "client_type" => "ios",
        "client_integrity" => %{"platform" => "web_turnstile", "token" => "turnstile-ok"}
      })

    assert conn.status == 409
    assert Jason.decode!(conn.resp_body)["error"] == "self_custody_handle_protected"
  end

  test "POST /api/v3/ops server-signs current did:elix publication, rejects private visibility, and enforces min_post_tier" do
    # Register native iOS client so we get a bearer session_token
    reg =
      post_json("/api/v3/auth/register", %{
        "handle" => "v3mobileposter",
        "auth_method" => "passkey",
        "auth_subject" => "ios-passkey-xyz",
        "client_type" => "ios",
        "client_integrity" => %{"platform" => "web_turnstile", "token" => "turnstile-ok"}
      })

    assert reg.status == 201
    reg_body = Jason.decode!(reg.resp_body)
    did = reg_body["account"]["did"]
    token = reg_body["session"]["session_token"]
    auth_header = [{"authorization", "Bearer #{token}"}]

    # Board creation requires a human qualification even for a Lv.1 board.
    assert {:ok, _} = HostedCustody.set_trust_tier(did, 2)

    board_conn =
      post_json(
        "/api/v3/boards",
        %{
          "title" => "台灣時事討論",
          "description" => "一般真人版",
          "min_post_tier" => 1,
          "client_integrity" => %{"platform" => "web_turnstile", "token" => "turnstile-ok"}
        },
        auth_header
      )

    assert board_conn.status == 201
    board_body = Jason.decode!(board_conn.resp_body)
    board_id = board_body["board"]["hosted_board_id"]
    assert board_body["min_post_tier"] == "sms_verified"
    assert board_body["min_trust_tier"] == 1
    assert {:ok, _} = HostedCustody.set_trust_tier(did, 0)

    # Private content fails closed (Constitution V2.0 Base Rule 2)
    priv_conn =
      post_json(
        "/api/v3/ops",
        %{
          "entity_type" => "note",
          "op_type" => "insert",
          "payload" => %{"visibility" => "private", "content" => "secret draft"}
        },
        auth_header
      )

    assert priv_conn.status == 422
    assert Jason.decode!(priv_conn.resp_body)["error"] == "private_content_not_relayable"

    # Lv.0 account is blocked from posting into Lv.1 board
    gated_conn =
      post_json(
        "/api/v3/ops",
        %{
          "entity_type" => "thread",
          "op_type" => "insert",
          "payload" => %{"boardId" => board_id, "title" => "Hello Lv1", "content" => "Blocked?"}
        },
        auth_header
      )

    assert gated_conn.status == 403
    gated_body = Jason.decode!(gated_conn.resp_body)
    assert gated_body["error"] == "posting_requires_tier"
    assert gated_body["required_trust_tier"] == 1
    assert gated_body["current_trust_tier"] == 0

    # Upgrade hosted account to Lv.1 and retry — server signs genuine did:elix Ed25519 op!
    assert {:ok, _} = HostedCustody.set_trust_tier(did, 1)
    assert DidAccountCache.reputation_tier(did) == "sms_verified"

    ok_conn =
      post_json(
        "/api/v3/ops",
        %{
          "entity_type" => "thread",
          "entity_id" => "thr_v3_001",
          "op_type" => "insert",
          "payload" => %{
            "boardId" => board_id,
            "title" => "Hello Lv1",
            "content" => "Real human!"
          }
        },
        auth_header
      )

    assert ok_conn.status == 202
    ok_body = Jason.decode!(ok_conn.resp_body)
    assert ok_body["accepted"] == true
    assert ok_body["author_did"] == did
    assert ok_body["custody_class"] == "hosted_custody"

    # The current publication is signed, and no Op is created.
    stored = AnsibleRelay.HostedContentStore.get("thread", "thr_v3_001")
    assert stored.author_did == did
    assert OpStore.create_op("thread", "thr_v3_001") == nil
    canonical_msg = HostedCustody.canonical_publication(stored.signed_document)
    assert IdentityCache.verify_signature(did, canonical_msg, stored.signature)
  end
end
