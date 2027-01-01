defmodule AnsibleRelay.V3ContentIdempotencyTest do
  use ExUnit.Case, async: false
  use Plug.Test
  import Ecto.Query
  import Plug.Conn, only: [put_req_header: 3, get_resp_header: 2]

  alias AnsibleRelay.{AbuseDetector, ContentIdempotency, HostedCustody, Repo}
  alias AnsibleRelay.Db.HostedContent
  alias AnsibleRelay.ForumHost.Store
  alias AnsibleRelay.Push.{TestSender, TokenRegistry, WakeScheduler}
  alias AnsibleRelay.Web.Router
  @opts Router.init([])

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    AbuseDetector.reset()
    {account, token} = account()
    {other, other_token} = account()
    %{account: account, token: token, other: other, other_token: other_token}
  end

  defp account do
    id = System.unique_integer([:positive])

    {:ok, account} =
      HostedCustody.register(%{
        handle: "idem_#{id}",
        auth_method: "email",
        auth_subject: "idem-#{id}@example.test"
      })

    {:ok, session} = HostedCustody.create_session(account, "ios", "test")
    {account, session.token}
  end

  defp board(account) do
    {:ok, board} =
      Store.create_board(%{
        intent_id: Ecto.UUID.generate(),
        author_did: account.did,
        title: "Idem #{System.unique_integer([:positive])}",
        description: "",
        tags: [],
        posting_policy: %{"min_post_tier" => 0}
      })

    board
  end

  defp post(token, body, headers \\ []) do
    c =
      conn(:post, "/api/v3/content", Jason.encode!(body))
      |> put_req_header("content-type", "application/json")

    c = if token, do: put_req_header(c, "authorization", "Bearer " <> token), else: c
    c = Enum.reduce(headers, c, fn {k, v}, acc -> put_req_header(acc, k, v) end)
    Router.call(c, @opts)
  end

  defp keyed(token, key, body, headers \\ []),
    do: post(token, body, [{"idempotency-key", key} | headers])

  defp json(conn), do: Jason.decode!(conn.resp_body)

  defp note(account, content \\ "hello") do
    %{
      "entity_type" => "note",
      "expected_author_did" => account.did,
      "payload" => %{"content" => content, "title" => "t", "visibility" => "public"}
    }
  end

  defp key, do: Ecto.UUID.generate()

  defp count_notes(did),
    do:
      Repo.aggregate(
        from(c in HostedContent, where: c.author_did == ^did and c.entity_type == "note"),
        :count
      )

  defp rows(account_id) do
    {:ok, bin} = Ecto.UUID.dump(account_id)

    Repo.query!(
      "SELECT idempotency_key, response_status, response_body, purged_at FROM content_idempotency_keys WHERE account_id = $1",
      [bin]
    ).rows
  end

  test "same key and same request replays the original 201 body with Idempotency-Replayed", ctx do
    k = key()
    first = keyed(ctx.token, k, note(ctx.account))
    assert first.status == 201
    assert get_resp_header(first, "idempotency-replayed") == []

    # createdAt differs between retries and is excluded from the fingerprint.
    retry_body = put_in(note(ctx.account), ["payload", "createdAt"], "2027-01-01T00:00:00Z")
    replay = keyed(ctx.token, k, retry_body)
    assert replay.status == 201
    assert replay.resp_body == first.resp_body
    assert get_resp_header(replay, "idempotency-replayed") == ["true"]
    assert count_notes(ctx.account.did) == 1
  end

  test "client alias keys and omitted entity_id fingerprint identically", ctx do
    k = key()
    b = board(ctx.account)

    body = %{
      "entity_type" => "thread",
      "expected_author_did" => ctx.account.did,
      "payload" => %{"boardId" => b.hosted_board_id, "title" => "T", "content" => "c"}
    }

    first = keyed(ctx.token, k, body)
    assert first.status == 201

    alias_body =
      put_in(body, ["payload"], %{
        "board_id" => b.hosted_board_id,
        "title" => "T",
        "content" => "c"
      })

    replay = keyed(ctx.token, k, alias_body)
    assert get_resp_header(replay, "idempotency-replayed") == ["true"]
    assert json(replay)["entity_id"] == json(first)["entity_id"]
  end

  test "same key with a different request is 422 idempotency_key_reused", ctx do
    k = key()
    assert keyed(ctx.token, k, note(ctx.account, "one")).status == 201
    reused = keyed(ctx.token, k, note(ctx.account, "two"))
    assert reused.status == 422
    assert json(reused)["error"] == "idempotency_key_reused"
    assert count_notes(ctx.account.did) == 1
  end

  test "same key while the first request is in flight is 409 idempotency_in_progress", ctx do
    k = key()
    {:ok, holder} = Postgrex.start_link(pg_opts())

    {:ok, _} =
      Postgrex.query(
        holder,
        "SELECT pg_advisory_lock(hashtextextended($1, 0))",
        [
          "content-idempotency:" <> ctx.account.id <> ":" <> k
        ]
      )

    busy = keyed(ctx.token, k, note(ctx.account))
    assert busy.status == 409
    assert json(busy)["error"] == "idempotency_in_progress"
    assert get_resp_header(busy, "retry-after") == ["1"]
    assert count_notes(ctx.account.did) == 0

    {:ok, _} = Postgrex.query(holder, "SELECT pg_advisory_unlock_all()", [])
    GenServer.stop(holder)
    assert keyed(ctx.token, k, note(ctx.account)).status == 201
  end

  test "failed first request stores nothing and the same key can be retried", ctx do
    k = key()

    bad = %{
      "entity_type" => "post",
      "expected_author_did" => ctx.account.did,
      "payload" => %{"threadId" => "missing-thread", "content" => "reply"}
    }

    failed = keyed(ctx.token, k, bad)
    assert failed.status in [404, 422]
    assert rows(ctx.account.id) == []

    retried = keyed(ctx.token, k, note(ctx.account))
    assert retried.status == 201
    assert get_resp_header(retried, "idempotency-replayed") == []
    assert [[_, 201, _, nil]] = rows(ctx.account.id)
  end

  test "keys are isolated per account", ctx do
    k = key()
    a = keyed(ctx.token, k, note(ctx.account, "mine"))
    b = keyed(ctx.other_token, k, note(ctx.other, "theirs"))
    assert a.status == 201
    assert b.status == 201
    assert get_resp_header(b, "idempotency-replayed") == []
    assert json(a)["entity_id"] != json(b)["entity_id"]
    assert json(b)["author_did"] == ctx.other.did
  end

  test "replay requires a valid session and the matching expected_author_did", ctx do
    k = key()
    assert keyed(ctx.token, k, note(ctx.account)).status == 201

    logged_out = keyed(nil, k, note(ctx.account))
    assert logged_out.status == 401

    switched = keyed(ctx.other_token, k, note(ctx.account))
    assert switched.status == 409
    assert json(switched)["error"] == "account_changed"

    missing = keyed(ctx.token, k, Map.delete(note(ctx.account), "expected_author_did"))
    assert missing.status == 422
    assert json(missing)["error"] == "expected_author_did_required"

    {:ok, _} = HostedCustody.revoke_session(ctx.token)
    revoked = keyed(ctx.token, k, note(ctx.account))
    assert revoked.status == 401
  end

  test "web cookie session can publish and replay", ctx do
    {:ok, web} = HostedCustody.create_session(ctx.account, "web", "test")
    k = key()

    call = fn origin ->
      c =
        conn(:post, "/api/v3/content", Jason.encode!(note(ctx.account)))
        |> put_req_header("content-type", "application/json")
        |> put_req_header("cookie", "elix_session=" <> web.token)
        |> put_req_header("idempotency-key", k)

      c = if origin, do: put_req_header(c, "origin", origin), else: c
      Router.call(c, @opts)
    end

    first = call.("http://localhost:5173")
    assert first.status == 201
    replay = call.("http://localhost:5173")
    assert replay.status == 201
    assert get_resp_header(replay, "idempotency-replayed") == ["true"]

    evil = call.("https://evil.example")
    assert evil.status == 403
    assert json(evil)["error"] == "invalid_origin"
    assert count_notes(ctx.account.did) == 1
  end

  test "reply replay does not schedule a second push", ctx do
    TestSender.reset()
    WakeScheduler.reset()
    b = board(ctx.account)

    thread =
      post(ctx.other_token, %{
        "entity_type" => "thread",
        "payload" => %{"boardId" => b.hosted_board_id, "title" => "T", "content" => "root"}
      })

    assert thread.status == 201
    thread_id = json(thread)["entity_id"]

    {:ok, _} =
      TokenRegistry.register(%{
        subject_did: ctx.other.did,
        device_id: "dev_idem",
        push_token: "tok_idem_" <> ctx.other.did,
        platform: "fcm",
        categories: ["reply"]
      })

    reply = %{
      "entity_type" => "post",
      "expected_author_did" => ctx.account.did,
      "payload" => %{"threadId" => thread_id, "content" => "reply", "visibility" => "public"}
    }

    k = key()
    assert keyed(ctx.token, k, reply).status == 201
    await_flush()
    assert length(TestSender.calls()) == 1

    # Clear the debounce entry so a wrongly re-scheduled wake would be sent.
    WakeScheduler.reset()
    replay = keyed(ctx.token, k, reply)
    assert get_resp_header(replay, "idempotency-replayed") == ["true"]
    await_flush()
    assert length(TestSender.calls()) == 1
  end

  test "expired keys are ignored on use and removed by the cleanup job", ctx do
    k = key()
    assert keyed(ctx.token, k, note(ctx.account)).status == 201
    {:ok, bin} = Ecto.UUID.dump(ctx.account.id)

    Repo.query!(
      "UPDATE content_idempotency_keys SET expires_at = (now() AT TIME ZONE 'utc') - interval '1 minute' WHERE account_id = $1",
      [bin]
    )

    # Expired: treated as new, so the same key with different content is not a reuse error.
    fresh = keyed(ctx.token, k, note(ctx.account, "after expiry"))
    assert fresh.status == 201
    assert get_resp_header(fresh, "idempotency-replayed") == []

    Repo.query!(
      "UPDATE content_idempotency_keys SET expires_at = (now() AT TIME ZONE 'utc') - interval '1 minute' WHERE account_id = $1",
      [bin]
    )

    assert {:ok, 1} = AnsibleRelay.ContentIdempotencyCleanupWorker.run_now()
    assert rows(ctx.account.id) == []
  end

  test "deleting the post purges the stored receipt and replays return 409 content_deleted",
       ctx do
    k = key()
    first = keyed(ctx.token, k, note(ctx.account))
    assert first.status == 201
    id = json(first)["entity_id"]

    deleted =
      conn(:delete, "/api/v3/content/note/" <> id, Jason.encode!(%{}))
      |> put_req_header("content-type", "application/json")
      |> put_req_header("authorization", "Bearer " <> ctx.token)
      |> Router.call(@opts)

    assert deleted.status == 200
    assert [[^k, nil, nil, purged_at]] = rows(ctx.account.id)
    refute is_nil(purged_at)

    replay = keyed(ctx.token, k, note(ctx.account))
    assert replay.status == 409
    assert json(replay)["error"] == "content_deleted"
    assert count_notes(ctx.account.did) == 1
  end

  test "requests without the header behave as before", ctx do
    body = Map.delete(note(ctx.account), "expected_author_did")
    a = post(ctx.token, body)
    b = post(ctx.token, body)
    assert a.status == 201
    assert b.status == 201
    assert json(a)["entity_id"] != json(b)["entity_id"]
    assert get_resp_header(a, "idempotency-replayed") == []
    assert rows(ctx.account.id) == []

    with_id = Map.put(body, "entity_id", "idem-dup")
    assert post(ctx.token, with_id).status == 201
    assert post(ctx.token, with_id).status == 409
  end

  test "key format: 1..255 visible ASCII, duplicates rejected, session checked first", ctx do
    for bad <- ["", String.duplicate("a", 256), "has space", "tab\there", "中文"] do
      r = keyed(ctx.token, bad, note(ctx.account))
      assert r.status == 422, inspect(bad)
      assert json(r)["error"] == "invalid_idempotency_key"
    end

    assert keyed(ctx.token, String.duplicate("a", 255), note(ctx.account)).status == 201
    assert keyed(nil, "bad key", note(ctx.account)).status == 401

    dup =
      conn(:post, "/api/v3/content", Jason.encode!(note(ctx.account)))
      |> put_req_header("content-type", "application/json")
      |> put_req_header("authorization", "Bearer " <> ctx.token)
      |> Map.update!(:req_headers, &(&1 ++ [{"idempotency-key", "a"}, {"idempotency-key", "b"}]))
      |> Router.call(@opts)

    assert dup.status == 422
  end

  test "Idempotency-Key on /api/v3/ops, PATCH and DELETE is rejected", ctx do
    ops =
      conn(:post, "/api/v3/ops", Jason.encode!(note(ctx.account)))
      |> put_req_header("content-type", "application/json")
      |> put_req_header("authorization", "Bearer " <> ctx.token)
      |> put_req_header("idempotency-key", key())
      |> Router.call(@opts)

    assert ops.status == 422
    assert json(ops)["error"] == "idempotency_not_supported"

    patch =
      conn(:patch, "/api/v3/content/note/whatever", Jason.encode!(%{"payload" => %{}}))
      |> put_req_header("content-type", "application/json")
      |> put_req_header("authorization", "Bearer " <> ctx.token)
      |> put_req_header("idempotency-key", key())
      |> Router.call(@opts)

    assert patch.status == 422
  end

  test "CORS exposes Idempotency-Replayed and allows the Idempotency-Key request header" do
    preflight =
      conn(:options, "/api/v3/content")
      |> put_req_header("origin", "http://localhost:5173")
      |> Router.call(@opts)

    assert "idempotency-replayed" in get_resp_header(preflight, "access-control-expose-headers")
    assert [allowed] = get_resp_header(preflight, "access-control-allow-headers")
    assert allowed =~ "idempotency-key"
  end

  test "replays do not consume content rate-limit quota", ctx do
    b = board(ctx.account)

    thread = fn content ->
      %{
        "entity_type" => "thread",
        "expected_author_did" => ctx.account.did,
        "payload" => %{"boardId" => b.hosted_board_id, "title" => "T", "content" => content}
      }
    end

    k = key()
    assert keyed(ctx.token, k, thread.("one")).status == 201

    # Drain the Lv.0 content bucket with replays plus new writes; replays must not count.
    replays = for _ <- 1..10, do: keyed(ctx.token, k, thread.("one"))
    assert Enum.all?(replays, &(get_resp_header(&1, "idempotency-replayed") == ["true"]))

    # Lv.0 burst is 3: the first insert used 1, so exactly 2 more new inserts fit.
    statuses = Enum.map(1..3, fn i -> keyed(ctx.token, key(), thread.("new #{i}")).status end)
    assert statuses == [201, 201, 429]

    # Control: without replays, plain inserts hit the same limit at the same point.
    {acct2, token2} = account()
    b2 = board(acct2)

    plain =
      Enum.map(1..4, fn i ->
        post(token2, %{
          "entity_type" => "thread",
          "payload" => %{"boardId" => b2.hosted_board_id, "title" => "T", "content" => "p#{i}"}
        }).status
      end)

    assert plain == [201, 201, 201, 429]
  end

  defp removal_thread(ctx, board, content \\ "thread") do
    body = %{
      "entity_type" => "thread",
      "expected_author_did" => ctx.account.did,
      "payload" => %{"boardId" => board.hosted_board_id, "title" => "T", "content" => content}
    }

    k = key()
    first = keyed(ctx.token, k, body)
    assert first.status == 201
    %{key: k, body: body, id: json(first)["entity_id"]}
  end

  defp stored(account, k) do
    Enum.find(rows(account.id), fn [stored_key | _] -> stored_key == k end)
  end

  defp assert_purged(ctx, %{key: k, body: body}) do
    assert [^k, nil, nil, purged] = stored(ctx.account, k)
    refute is_nil(purged)
    replay = keyed(ctx.token, k, body)
    assert replay.status == 409
    assert json(replay)["error"] == "content_deleted"
  end

  test "board moderation removal purges the receipt; locking a thread does not", ctx do
    b = board(ctx.other)
    t = removal_thread(ctx, b)

    action = fn name ->
      AnsibleRelay.ForumHost.Moderation.create_action(%{
        moderator_did: ctx.other.did,
        board_id: b.hosted_board_id,
        target_ref: t.id,
        action: name,
        reason_code: "spam"
      })
    end

    assert {:ok, _} = action.("lock_thread")
    assert [_, 201, body, nil] = stored(ctx.account, t.key)
    assert is_binary(body)

    assert {:error, :rollback_removal} =
             Repo.transaction(fn ->
               assert {:ok, _} = action.("remove_post_from_board")
               assert [_, nil, nil, _] = stored(ctx.account, t.key)
               Repo.rollback(:rollback_removal)
             end)

    assert [_, 201, _, nil] = stored(ctx.account, t.key)
    assert {:ok, _} = action.("remove_post_from_board")
    assert_purged(ctx, t)
  end

  test "safety decision removal purges the receipt", ctx do
    b = board(ctx.other)
    t = removal_thread(ctx, b)
    old = System.get_env("ELIX_SAFETY_ADMIN_DIDS")
    System.put_env("ELIX_SAFETY_ADMIN_DIDS", ctx.other.did)

    on_exit(fn ->
      if old,
        do: System.put_env("ELIX_SAFETY_ADMIN_DIDS", old),
        else: System.delete_env("ELIX_SAFETY_ADMIN_DIDS")
    end)

    e =
      Repo.insert!(%AnsibleRelay.Db.SafetyEvent{
        event_type: "report_content",
        reporter_did: ctx.other.did,
        subject_did: ctx.account.did,
        target_kind: "thread",
        target_ref: "thread:" <> t.id,
        reason_code: "spam",
        status: "open"
      })

    assert {:ok, _} =
             AnsibleRelay.SafetyQueue.decide(ctx.other.did, %{
               "id" => e.id,
               "decision" => "remove",
               "reason" => "test removal",
               "public_reason" => "spam"
             })

    assert_purged(ctx, t)
  end

  test "direct soft and hard deletes purge stored receipts", ctx do
    for sql <- [
          "UPDATE hosted_contents SET deleted = true WHERE entity_type = 'note' AND entity_id = $1",
          "DELETE FROM hosted_contents WHERE entity_type = 'note' AND entity_id = $1"
        ] do
      k = key()
      body = note(ctx.account, sql)
      first = keyed(ctx.token, k, body)
      assert first.status == 201
      Repo.query!(sql, [json(first)["entity_id"]])
      assert_purged(ctx, %{key: k, body: body})
    end
  end

  test "deleting a hosted account removes its idempotency records", ctx do
    assert keyed(ctx.token, key(), note(ctx.account)).status == 201
    assert length(rows(ctx.account.id)) == 1
    Repo.delete!(ctx.account)
    assert rows(ctx.account.id) == []
  end

  test "unfollowing purges only that author's follow receipt", ctx do
    {target, _} = account()

    follow = fn author ->
      %{
        "entity_type" => "follow",
        "expected_author_did" => author.did,
        "entity_id" => target.did,
        "payload" => %{"targetDid" => target.did}
      }
    end

    ka = key()
    kb = key()
    assert keyed(ctx.token, ka, follow.(ctx.account)).status == 201
    assert keyed(ctx.other_token, kb, follow.(ctx.other)).status == 201

    assert {:ok, _} =
             AnsibleRelay.HostedContentStore.write(nil, ctx.account, %{
               "entity_type" => "follow",
               "entity_id" => target.did,
               "action" => "delete"
             })

    assert [_, nil, nil, purged] = stored(ctx.account, ka)
    refute is_nil(purged)
    assert [_, 201, body, nil] = stored(ctx.other, kb)
    assert is_binary(body)
  end

  defp await_flush do
    :sys.get_state(WakeScheduler)
    Process.sleep(Application.fetch_env!(:ansible_relay, :push_wake_debounce_ms) + 50)
    :sys.get_state(WakeScheduler)
    WakeScheduler.drain()
  end

  defp pg_opts do
    cfg = Application.get_env(:ansible_relay, Repo)

    [
      hostname: cfg[:hostname],
      port: cfg[:port] || 5432,
      username: cfg[:username],
      password: cfg[:password] || "",
      database: cfg[:database]
    ]
  end
end
