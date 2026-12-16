defmodule AnsibleRelay.Web.V3ReadPlaneTest do
  use ExUnit.Case, async: false
  use Plug.Test

  alias AnsibleRelay.{HostedCustody, Repo}
  alias AnsibleRelay.ClientIntegrity.ChallengeStore
  alias AnsibleRelay.Db.ForumHostModerationAction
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
      web_recaptcha: AnsibleRelay.RecaptchaFixture.config("ok")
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

  test "writes via POST /api/v3/ops are immediately readable on single-server Read Plane with sort, human filter, search, and audit log" do
    {guest_did, guest_token} = register_user("guest_reader", "sub-guest")
    {human_did, human_token} = register_user("verified_alice", "sub-alice")
    assert {:ok, _} = HostedCustody.set_trust_tier(human_did, 2)

    guest_auth = [{"authorization", "Bearer #{guest_token}"}]
    human_auth = [{"authorization", "Bearer #{human_token}"}]

    # Create open board (Lv.0) so both Lv.0 and Lv.2 can post
    board_conn =
      post_json(
        "/api/v3/boards",
        %{
          "title" => "開放廣場",
          "description" => "測試看板",
          "min_post_tier" => 0,
          "client_integrity" => %{"platform" => "web_recaptcha", "token" => "ok"}
        },
        human_auth
      )

    assert board_conn.status == 201
    board_id = Jason.decode!(board_conn.resp_body)["board"]["hosted_board_id"]

    # Verified Lv.2 human posts first
    p1 =
      post_json(
        "/api/v3/ops",
        %{
          "entity_type" => "thread",
          "entity_id" => "thr_human_1",
          "op_type" => "insert",
          "payload" => %{
            "boardId" => board_id,
            "title" => "深度政策討論",
            "content" => "這是一篇真人發文"
          }
        },
        human_auth
      )

    assert p1.status == 202

    # Lv.0 guest posts second (newer chronologically)
    p2 =
      post_json(
        "/api/v3/ops",
        %{
          "entity_type" => "thread",
          "entity_id" => "thr_guest_2",
          "op_type" => "insert",
          "payload" => %{
            "boardId" => board_id,
            "title" => "訪客測試",
            "content" => "訪客路過"
          }
        },
        guest_auth
      )

    assert p2.status == 202

    # Verified human replies to guest thread
    r1 =
      post_json(
        "/api/v3/ops",
        %{
          "entity_type" => "post",
          "entity_id" => "post_reply_1",
          "op_type" => "insert",
          "payload" => %{
            "boardId" => board_id,
            "threadId" => "thr_guest_2",
            "content" => "真人回覆"
          }
        },
        human_auth
      )

    assert r1.status == 202

    # 1. Chronological explore returns newest first (0ms Read-Your-Own-Writes!)
    exp_chrono = get_json("/api/v1/explore?sort=chronological")
    assert exp_chrono.status == 200
    chrono_ids = Enum.map(Jason.decode!(exp_chrono.resp_body)["items"], & &1["entity_id"])
    assert Enum.take(chrono_ids, 3) == ["post_reply_1", "thr_guest_2", "thr_human_1"]

    # 2. Human-weighted sort ranks Lv.2 items ahead of Lv.0 items
    exp_human = get_json("/api/v1/explore?sort=human_weighted")
    assert exp_human.status == 200
    human_ids = Enum.map(Jason.decode!(exp_human.resp_body)["items"], & &1["entity_id"])
    assert Enum.take(human_ids, 2) == ["post_reply_1", "thr_human_1"]

    first =
      get_json("/api/v1/explore?sort=human_weighted&limit=2")
      |> Map.fetch!(:resp_body)
      |> Jason.decode!()

    assert first["has_more"]
    assert first["next_cursor"] <= 9_007_199_254_740_991

    second =
      get_json("/api/v1/explore?sort=human_weighted&limit=2&cursor=#{first["next_cursor"]}")
      |> Map.fetch!(:resp_body)
      |> Jason.decode!()

    assert Enum.map(first["items"] ++ second["items"], & &1["entity_id"]) == human_ids
    refute second["has_more"]

    for url <- [
          "/api/v1/home?sort=human_weighted",
          "/api/v1/board-feed?board_id=#{board_id}&sort=human_weighted"
        ] do
      read = fn suffix ->
        get_json(url <> suffix, guest_auth) |> Map.fetch!(:resp_body) |> Jason.decode!()
      end

      full = read.("")["items"]
      assert length(full) >= 2

      pages =
        Enum.map_reduce(full, "", fn expected, suffix ->
          page = read.("&limit=1" <> suffix)
          assert [^expected] = page["items"]
          {expected, "&cursor=#{page["next_cursor"]}"}
        end)

      assert {^full, last} = pages
      assert read.(last)["items"] == []
    end

    # 3. One-click "verified humans only" filter (`min_trust_tier=1`) hides Lv.0 posts
    filtered = get_json("/api/v1/board-feed?board_id=#{board_id}&min_trust_tier=1")
    assert filtered.status == 200
    filtered_items = Jason.decode!(filtered.resp_body)["items"]
    assert Enum.all?(filtered_items, &(&1["trust_tier"] >= 1))
    refute Enum.any?(filtered_items, &(&1["entity_id"] == "thr_guest_2"))

    # 4. Thread feed returns replies directly
    thread_conn = get_json("/api/v1/thread/thr_guest_2?min_trust_tier=2")
    assert thread_conn.status == 200
    thread_items = Jason.decode!(thread_conn.resp_body)["items"]
    assert Enum.map(thread_items, & &1["entity_id"]) == ["post_reply_1"]

    # 5. Follow op immediately populates /api/v1/home for the follower
    follow_conn =
      post_json(
        "/api/v3/ops",
        %{
          "entity_type" => "follow",
          "entity_id" => human_did,
          "op_type" => "insert",
          "payload" => %{"targetDid" => human_did}
        },
        guest_auth
      )

    assert follow_conn.status == 202

    home_conn = get_json("/api/v1/home", guest_auth)
    assert home_conn.status == 200
    home_authors = Enum.map(Jason.decode!(home_conn.resp_body)["items"], & &1["author_did"])
    assert home_authors != []
    assert Enum.all?(home_authors, &(&1 == human_did))

    # 6. Unified search finds both hosted accounts and public posts
    search_conn = get_json("/api/v1/search?q=verified_alice")
    assert search_conn.status == 200
    search_body = Jason.decode!(search_conn.resp_body)
    assert Enum.any?(search_body["actors"], &(&1["handle"] == "verified_alice"))

    post_search = get_json("/api/v1/search?q=%E6%B7%B1%E5%BA%A6%E6%94%BF%E7%AD%96")
    assert post_search.status == 200

    assert Enum.any?(
             Jason.decode!(post_search.resp_body)["posts"],
             &(&1["entity_id"] == "thr_human_1")
           )

    # 7. Public board Audit Log returns moderation actions transparently
    %ForumHostModerationAction{}
    |> ForumHostModerationAction.changeset(%{
      action: "lock_thread",
      target_ref: "thread:thr_guest_2",
      board_id: board_id,
      moderator_did: human_did,
      reason_code: "spam"
    })
    |> Repo.insert!()

    audit_conn = get_json("/api/v1/boards/#{board_id}/audit-log")
    assert audit_conn.status == 200
    audit_body = Jason.decode!(audit_conn.resp_body)
    assert audit_body["board_id"] == board_id

    assert Enum.any?(
             audit_body["actions"],
             &(&1["action"] == "lock_thread" and &1["reason_code"] == "spam")
           )

    # 8. Delete op immediately removes item from Read Plane
    del_conn =
      post_json(
        "/api/v3/ops",
        %{
          "entity_type" => "thread",
          "entity_id" => "thr_guest_2",
          "op_type" => "delete",
          "payload" => %{"boardId" => board_id}
        },
        guest_auth
      )

    assert del_conn.status == 202

    after_del = get_json("/api/v1/board-feed?board_id=#{board_id}")

    refute Enum.any?(
             Jason.decode!(after_del.resp_body)["items"],
             &(&1["entity_id"] == "thr_guest_2")
           )

    assert guest_did != human_did
  end
end
