defmodule AnsibleRelay.AccountNotificationsTest do
  use ExUnit.Case, async: false
  use Plug.Test
  alias AnsibleRelay.{Repo, HostedCustody, HostedContentStore, AccountNotifications}
  alias AnsibleRelay.Db.{LegacyAccountMapping, ReadFollowEdge}
  alias AnsibleRelay.Push.TokenRegistry
  alias AnsibleRelay.Web.Router

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    {owner, token} = account()
    {actor, _} = account()
    old = "did:key:old-notifications"

    Repo.insert!(%LegacyAccountMapping{
      source_did: old,
      source_handle: "old",
      target_did: owner.did,
      consent_ref: "test",
      fingerprint: "test",
      summary: %{},
      completed_at: DateTime.utc_now()
    })

    %{owner: owner, token: token, actor: actor, old: old}
  end

  defp account do
    id = System.unique_integer([:positive])

    {:ok, account} =
      HostedCustody.register(%{
        handle: "notif_#{id}",
        auth_method: "email",
        auth_subject: "notif-#{id}@test.invalid"
      })

    {:ok, session} = HostedCustody.create_session(account, "ios", "test")
    {account, session.token}
  end

  defp write(account, type, id, payload, action \\ "insert") do
    {:ok, row} =
      HostedContentStore.write(nil, account, %{
        "entity_type" => type,
        "entity_id" => id,
        "action" => action,
        "payload" => payload
      })

    row
  end

  defp request(method, path, token, data \\ %{}) do
    c =
      conn(method, path, Jason.encode!(data))
      |> put_req_header("content-type", "application/json")

    c = if token, do: put_req_header(c, "authorization", "Bearer " <> token), else: c
    Router.call(c, Router.init([]))
  end

  test "mapped mentions, personal replies and current followers retain stable IDs", c do
    write(c.owner, "note", "note", %{"visibility" => "public", "body" => "N"})
    write(c.actor, "comment", "reply", %{"targetId" => "note", "content" => "R"})

    write(c.actor, "comment", "mention", %{
      "targetId" => "note",
      "content" => "M",
      "mentionDids" => [c.old]
    })

    write(c.owner, "comment", "self", %{"targetId" => "note", "content" => "Self"})

    Repo.insert!(%ReadFollowEdge{
      follower_did: c.actor.did,
      author_did: c.owner.did,
      created_at: DateTime.utc_now()
    })

    assert {:ok, page} = AccountNotifications.list(c.owner.did)
    assert page.source_dids == [c.old]

    assert MapSet.new(Enum.map(page.items, & &1.id)) ==
             MapSet.new(["reply:reply", "mention:mention", "follower:#{c.actor.did}"])

    assert Enum.find(page.items, &(&1.id == "reply:reply")).targetType == "note"
    assert "reply:mention" in Enum.find(page.items, &(&1.id == "mention:mention")).readAliases
    assert {:ok, %{items: []}} = AccountNotifications.list(c.actor.did)
    write(c.owner, "note", "note", %{}, "delete")
    assert {:ok, %{items: [%{type: "new_follower"}]}} = AccountNotifications.list(c.owner.did)
  end

  test "account comes from session and malformed cursors fail closed", c do
    assert request(:get, "/api/v3/notifications", nil).status == 401
    response = request(:get, "/api/v3/notifications?subject_did=did:key:other", c.token)
    assert Jason.decode!(response.resp_body)["account_did"] == c.owner.did
    assert get_resp_header(response, "cache-control") == ["no-store"]
    assert request(:get, "/api/v3/notifications?cursor=invalid", c.token).status == 422
  end

  test "reaction targets, private parents and deleted nested parents stay bounded", c do
    {:ok, board} =
      AnsibleRelay.ForumHost.Store.create_board(%{
        intent_id: Ecto.UUID.generate(),
        author_did: c.owner.did,
        title: "Notifications",
        description: "",
        tags: [],
        posting_policy: %{"min_post_tier" => 0}
      })

    write(c.owner, "thread", "thread", %{"boardId" => board.hosted_board_id, "title" => "Thread"})
    parent = write(c.owner, "post", "parent", %{"threadId" => "thread", "content" => "P"})

    write(c.actor, "reaction", "reaction", %{
      "targetType" => "post",
      "targetId" => "parent",
      "reactionType" => "heart"
    })

    write(c.actor, "post", "nested", %{
      "threadId" => "thread",
      "parentPostId" => "parent",
      "content" => "N"
    })

    assert {:ok, page} = AccountNotifications.list(c.owner.did)
    assert Enum.find(page.items, &(&1.type == "reaction")).targetId == "thread"
    Repo.update!(Ecto.Changeset.change(parent, visibility: "unlisted"))
    assert {:ok, %{items: []}} = AccountNotifications.list(c.owner.did)
    write(c.owner, "post", "parent", %{}, "delete")
    assert {:ok, %{items: []}} = AccountNotifications.list(c.owner.did)
  end

  test "a mapped public mention wakes only the V3 device and reads never send historical pushes",
       c do
    alias AnsibleRelay.Push.{WakeScheduler, TestSender}
    WakeScheduler.reset()
    TestSender.reset()

    {:ok, _} =
      TokenRegistry.register(%{
        subject_did: c.owner.did,
        device_id: "phone",
        push_token: "new-device",
        platform: "apns",
        categories: ["mention"]
      })

    {:ok, _} =
      TokenRegistry.register(%{
        subject_did: c.old,
        device_id: "old-phone",
        push_token: "old-device",
        platform: "apns",
        categories: ["mention"]
      })

    write(c.owner, "note", "note", %{"visibility" => "public", "body" => "N"})

    row =
      write(c.actor, "comment", "mention", %{
        "targetId" => "note",
        "content" => "M",
        "mentionDids" => [c.old, c.owner.did]
      })

    assert {:ok, _} = AccountNotifications.list(c.owner.did)
    assert TestSender.calls() == []
    WakeScheduler.publication_accepted(row, "insert")
    :sys.get_state(WakeScheduler)
    Process.sleep(180)
    :sys.get_state(WakeScheduler)
    WakeScheduler.drain()
    assert [%{token: "new-device"}] = TestSender.calls()
    TestSender.reset()
    assert {:ok, _} = AccountNotifications.list(c.owner.did)
    assert TestSender.calls() == []
    WakeScheduler.reset()
  end

  test "pagination handles identical timestamps without duplicating or losing followers", c do
    now = DateTime.utc_now()

    for i <- 1..53,
        do:
          Repo.insert!(%ReadFollowEdge{
            follower_did: "did:key:f#{i}",
            author_did: c.owner.did,
            created_at: now
          })

    assert {:ok, first} = AccountNotifications.list(c.owner.did)
    assert first.has_more
    assert length(first.items) == 50

    assert {:ok, second} =
             AccountNotifications.list(c.owner.did, %{"cursor" => first.next_cursor})

    assert length(second.items) == 3
    refute second.has_more
    assert length(Enum.uniq_by(first.items ++ second.items, & &1.id)) == 53
  end

  test "full pages reuse shared parents without retaining visibility between requests", c do
    write(c.owner, "note", "shared-root", %{"body" => "Root", "visibility" => "public"})

    for n <- 1..50,
        do:
          write(c.actor, "comment", "bulk-#{n}", %{
            "targetId" => "shared-root",
            "content" => "Reply"
          })

    parent = self()
    handler = "notifications-query-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:ansible_relay, :repo, :query],
      fn _, _, _, _ -> send(parent, :notification_query) end,
      nil
    )

    try do
      assert {:ok, %{items: items}} = AccountNotifications.list(c.owner.did)
      assert length(items) == 50
      count = count_queries(0)
      assert count <= 25, "notification page issued #{count} queries (budget: 25)"
    after
      :telemetry.detach(handler)
    end

    write(c.owner, "note", "shared-root", %{}, "delete")
    assert {:ok, %{items: []}} = AccountNotifications.list(c.owner.did)
  end

  test "earlier participation selects later replies but not historical or deleted participation",
       c do
    root = write(c.actor, "note", "other-root", %{"body" => "Root", "visibility" => "public"})

    write(c.actor, "comment", "before", %{
      "targetId" => root.entity_id,
      "threadId" => root.entity_id,
      "content" => "Before"
    })

    own =
      write(c.owner, "comment", "participation", %{
        "targetId" => root.entity_id,
        "threadId" => root.entity_id,
        "content" => "Participating"
      })

    write(c.actor, "comment", "after", %{
      "targetId" => root.entity_id,
      "threadId" => root.entity_id,
      "content" => "After"
    })

    assert {:ok, %{items: [%{id: "reply:after"}]}} = AccountNotifications.list(c.owner.did)
    write(c.owner, "comment", own.entity_id, %{}, "delete")
    assert {:ok, %{items: []}} = AccountNotifications.list(c.owner.did)
  end

  defp count_queries(count) do
    receive do
      :notification_query -> count_queries(count + 1)
    after
      0 -> count
    end
  end

  test "V3 device renewal removes only mapped same-device registrations", c do
    for {did, device} <- [{c.old, "phone"}, {c.old, "other-phone"}, {c.actor.did, "phone"}] do
      assert {:ok, _} =
               TokenRegistry.register(%{
                 subject_did: did,
                 device_id: device,
                 push_token: "old",
                 platform: "apns",
                 categories: ["reply"]
               })
    end

    params = %{
      "subject_did" => c.actor.did,
      "device_id" => "phone",
      "push_token" => "new",
      "platform" => "apns",
      "categories" => ["reply", "reaction"]
    }

    assert request(:post, "/api/v3/push/tokens", nil, params).status == 401
    assert request(:post, "/api/v3/push/tokens", c.token, params).status == 200
    assert TokenRegistry.lookup(c.owner.did, "phone").push_token == "new"
    assert TokenRegistry.lookup(c.old, "phone") == nil
    assert TokenRegistry.lookup(c.old, "other-phone") != nil
    assert TokenRegistry.lookup(c.actor.did, "phone").push_token == "old"

    assert request(:post, "/api/v3/push/tokens/unregister", c.token, %{"device_id" => "phone"}).status ==
             200

    assert TokenRegistry.lookup(c.owner.did, "phone") == nil
  end
end
