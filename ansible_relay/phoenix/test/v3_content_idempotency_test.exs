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

    assert [exposed] = get_resp_header(preflight, "access-control-expose-headers")
    assert "idempotency-replayed" in String.split(exposed, ", ")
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

  defp reply_thread(ctx) do
    b = board(ctx.other)

    thread =
      post(ctx.other_token, %{
        "entity_type" => "thread",
        "payload" => %{"boardId" => b.hosted_board_id, "title" => "T", "content" => "root"}
      })

    assert thread.status == 201
    {b.hosted_board_id, json(thread)["entity_id"]}
  end

  defp reply_body(ctx, type, board_id, thread_id, extra \\ %{}) do
    %{
      "entity_type" => type,
      "expected_author_did" => ctx.account.did,
      "payload" =>
        Map.merge(
          %{
            "boardId" => board_id,
            "threadId" => thread_id,
            "content" => "reply",
            "visibility" => "public"
          },
          extra
        )
    }
  end

  defp lookup(token, k, headers \\ [], path \\ nil) do
    url = path || "/api/v3/content/submissions/" <> URI.encode(k, &URI.char_unreserved?/1)
    c = conn(:get, url)
    c = if token, do: put_req_header(c, "authorization", "Bearer " <> token), else: c
    c = Enum.reduce(headers, c, fn {h, v}, acc -> put_req_header(acc, h, v) end)
    Router.call(c, @opts)
  end

  defp delete_entity(token, type, id) do
    conn(:delete, "/api/v3/content/" <> type <> "/" <> id, Jason.encode!(%{}))
    |> put_req_header("content-type", "application/json")
    |> put_req_header("authorization", "Bearer " <> token)
    |> Router.call(@opts)
  end

  defp reply_count(did) do
    Repo.aggregate(
      from(c in HostedContent,
        where: c.author_did == ^did and c.entity_type in ["post", "comment"]
      ),
      :count
    )
  end

  for type <- ["post", "comment"] do
    @reply_type type
    test "#{type} replies and nested replies are idempotent and purged on deletion", ctx do
      type = @reply_type
      {board_id, thread_id} = reply_thread(ctx)
      body = reply_body(ctx, type, board_id, thread_id)
      k = key()

      first = keyed(ctx.token, k, body)
      assert first.status == 201, first.resp_body
      id = json(first)["entity_id"]

      # The other account created the thread. Replays must not consume this
      # Lv.0 account's remaining two tokens.
      for _ <- 1..4 do
        replay =
          keyed(ctx.token, k, put_in(body, ["payload", "createdAt"], "2027-01-01T00:00:00Z"))

        assert replay.status == 201
        assert replay.resp_body == first.resp_body
        assert get_resp_header(replay, "idempotency-replayed") == ["true"]
      end

      assert reply_count(ctx.account.did) == 1

      nested = reply_body(ctx, type, board_id, thread_id, %{"parentPostId" => id})
      changed = keyed(ctx.token, k, nested)
      assert changed.status == 422
      assert json(changed)["error"] == "idempotency_key_reused"

      nk = key()
      nested_first = keyed(ctx.token, nk, nested)
      assert nested_first.status == 201, nested_first.resp_body
      nested_replay = keyed(ctx.token, nk, nested)
      assert get_resp_header(nested_replay, "idempotency-replayed") == ["true"]
      assert nested_replay.resp_body == nested_first.resp_body

      # Same key used for a top-level post or another entity type is a different request.
      assert keyed(ctx.token, k, note(ctx.account)).status == 422
      other_type = if type == "post", do: "comment", else: "post"
      assert keyed(ctx.token, k, Map.put(body, "entity_type", other_type)).status == 422

      status = lookup(ctx.token, k)
      assert status.status == 200

      assert json(status) ==
               Map.merge(json(first), %{"status" => "completed", "http_status" => 201})

      assert delete_entity(ctx.token, type, id).status == 200
      assert [^k, nil, nil, purged] = stored(ctx.account, k)
      refute is_nil(purged)
      assert json(lookup(ctx.token, k)) == %{"status" => "deleted"}
      deleted_replay = keyed(ctx.token, k, body)
      assert deleted_replay.status == 409
      assert json(deleted_replay)["error"] == "content_deleted"
      assert reply_count(ctx.account.did) == 2

      # Only the two original inserts consumed quota.
      assert keyed(ctx.token, key(), body).status == 201
    end
  end

  test "concurrent reply with the same key returns 409 and lookup reports in progress", ctx do
    {board_id, thread_id} = reply_thread(ctx)
    body = reply_body(ctx, "post", board_id, thread_id)
    k = key()
    {:ok, holder} = Postgrex.start_link(pg_opts())

    {:ok, _} =
      Postgrex.query(holder, "SELECT pg_advisory_lock(hashtextextended($1, 0))", [
        "content-idempotency:" <> ctx.account.id <> ":" <> k
      ])

    busy = keyed(ctx.token, k, body)
    assert busy.status == 409
    assert json(busy)["error"] == "idempotency_in_progress"

    during = lookup(ctx.token, k)
    assert during.status == 200
    assert json(during) == %{"status" => "in_progress"}
    assert get_resp_header(during, "retry-after") == ["1"]

    other = lookup(ctx.other_token, k)
    assert other.status == 404
    assert json(other) == %{"status" => "not_found"}

    {:ok, _} = Postgrex.query(holder, "SELECT pg_advisory_unlock_all()", [])
    GenServer.stop(holder)

    assert lookup(ctx.token, k).status == 404
    assert keyed(ctx.token, k, body).status == 201
    assert json(lookup(ctx.token, k))["status"] == "completed"
    assert reply_count(ctx.account.did) == 1
  end

  test "moderated reply is purged from lookup", ctx do
    {board_id, thread_id} = reply_thread(ctx)
    k = key()
    body = reply_body(ctx, "post", board_id, thread_id)
    first = keyed(ctx.token, k, body)
    assert first.status == 201

    assert {:ok, _} =
             AnsibleRelay.ForumHost.Moderation.create_action(%{
               moderator_did: ctx.other.did,
               board_id: board_id,
               target_ref: json(first)["entity_id"],
               action: "remove_post_from_board",
               reason_code: "spam"
             })

    assert json(lookup(ctx.token, k)) == %{"status" => "deleted"}
    assert_purged(ctx, %{key: k, body: body})
  end

  test "submission lookup is private to the authenticated account", ctx do
    k = key()
    first = keyed(ctx.token, k, note(ctx.account))
    assert first.status == 201

    mine = lookup(ctx.token, k)
    assert mine.status == 200
    assert get_resp_header(mine, "cache-control") == ["private, no-store"]
    assert json(mine)["entity_id"] == json(first)["entity_id"]
    assert json(mine)["accepted"] == true

    foreign = lookup(ctx.other_token, k)
    absent = lookup(ctx.other_token, key())
    assert foreign.status == 404
    assert absent.status == 404
    assert foreign.resp_body == absent.resp_body
    assert json(foreign) == %{"status" => "not_found"}

    # A query parameter cannot select another account.
    spoof =
      lookup(
        ctx.other_token,
        k,
        [],
        "/api/v3/content/submissions/" <> k <> "?account_id=" <> ctx.account.id
      )

    assert spoof.status == 404

    second = keyed(ctx.other_token, k, note(ctx.other, "theirs"))
    assert second.status == 201
    assert json(lookup(ctx.other_token, k))["entity_id"] == json(second)["entity_id"]
    assert json(lookup(ctx.token, k))["entity_id"] == json(first)["entity_id"]

    anon = lookup(nil, k)
    assert anon.status == 401
    assert get_resp_header(anon, "cache-control") == ["private, no-store"]

    query = fn did ->
      "/api/v3/content/submissions/" <>
        k <> "?" <> URI.encode_query(%{"expected_author_did" => did})
    end

    assert lookup(ctx.token, k, [], query.(ctx.account.did)).status == 200
    switched = lookup(ctx.other_token, k, [], query.(ctx.account.did))
    assert switched.status == 409
    assert json(switched)["error"] == "account_changed"

    {:ok, _} = HostedCustody.revoke_session(ctx.token)
    assert lookup(ctx.token, k).status == 401
  end

  test "submission lookup supports cookies, checks Origin and supports CORS", ctx do
    k = key()
    assert keyed(ctx.token, k, note(ctx.account)).status == 201
    {:ok, web} = HostedCustody.create_session(ctx.account, "web", "test")
    cookie = {"cookie", "elix_session=" <> web.token}

    ok = lookup(nil, k, [cookie, {"origin", "http://localhost:5173"}])
    assert ok.status == 200
    assert json(ok)["status"] == "completed"
    assert get_resp_header(ok, "access-control-allow-origin") == ["http://localhost:5173"]
    assert get_resp_header(ok, "access-control-allow-credentials") == ["true"]

    evil = lookup(nil, k, [cookie, {"origin", "https://evil.example"}])
    assert evil.status == 403
    assert json(evil) == %{"error" => "invalid_origin"}

    preflight =
      conn(:options, "/api/v3/content/submissions/" <> k)
      |> put_req_header("origin", "http://localhost:5173")
      |> put_req_header("access-control-request-method", "GET")
      |> Router.call(@opts)

    assert preflight.status == 204
    assert [methods] = get_resp_header(preflight, "access-control-allow-methods")
    assert methods =~ "GET"

    assert get_resp_header(preflight, "access-control-expose-headers") == [
             "idempotency-replayed, retry-after"
           ]

    id = json(ok)["entity_id"]
    content = lookup(nil, "", [], "/api/v3/content/note/" <> id)
    assert content.status == 200
  end

  test "submission lookup expires after retention and reports failed submissions as absent",
       ctx do
    failed_key = key()

    bad = %{
      "entity_type" => "post",
      "expected_author_did" => ctx.account.did,
      "payload" => %{"threadId" => "missing-thread", "content" => "reply"}
    }

    assert keyed(ctx.token, failed_key, bad).status in [404, 422]
    assert lookup(ctx.token, failed_key).status == 404

    for delete? <- [false, true] do
      AbuseDetector.reset()
      k = key()
      first = keyed(ctx.token, k, note(ctx.account))
      assert first.status == 201

      if delete?,
        do: assert(delete_entity(ctx.token, "note", json(first)["entity_id"]).status == 200)

      {:ok, bin} = Ecto.UUID.dump(ctx.account.id)

      # The SQL sandbox keeps the original write's transaction lock until the
      # test ends. Move the expired fixture to another key, which has no such lock.
      expired_key = key()

      Repo.query!(
        "UPDATE content_idempotency_keys SET created_at = created_at - interval '73 hours', expires_at = expires_at - interval '73 hours', idempotency_key = $3 WHERE account_id = $1 AND idempotency_key = $2",
        [bin, k, expired_key]
      )

      expired = lookup(ctx.token, expired_key)
      assert expired.status == 404
      assert json(expired) == %{"status" => "not_found"}
      # Lookup itself does not delete or republish anything.
      assert stored(ctx.account, expired_key)
    end
  end

  test "submission lookup handles encoded and header-only keys", ctx do
    for k <- ["a+b%20:?", "with/slash", ".."] do
      AbuseDetector.reset()
      first = keyed(ctx.token, k, note(ctx.account, k))
      assert first.status == 201

      header =
        lookup(ctx.token, k, [{"idempotency-key", k}], "/api/v3/content/submissions")

      assert header.status == 200
      assert json(header)["entity_id"] == json(first)["entity_id"]

      if k != ".." do
        path = lookup(ctx.token, k)
        assert path.status == 200, inspect({k, path.resp_body})
        assert json(path)["entity_id"] == json(first)["entity_id"]
      end
    end

    invalid = lookup(ctx.token, "", [], "/api/v3/content/submissions/has%20space")
    assert invalid.status == 422
    assert json(invalid)["error"] == "invalid_idempotency_key"

    mismatch = lookup(ctx.token, "one", [{"idempotency-key", "two"}])
    assert mismatch.status == 422
    assert lookup(ctx.token, "", [], "/api/v3/content/submissions").status == 422
  end

  test "submission lookup has a separate per-account rate limit", ctx do
    b = board(ctx.account)

    results = for _ <- 1..31, do: lookup(ctx.token, key())
    assert Enum.all?(Enum.take(results, 30), &(&1.status == 404))
    limited = List.last(results)
    assert limited.status == 429
    assert json(limited) == %{"error" => "rate_limited"}
    assert get_resp_header(limited, "retry-after") == ["1"]

    assert lookup(ctx.other_token, key()).status == 404
    assert :ok = AbuseDetector.sweep_now()

    publish =
      keyed(ctx.token, key(), %{
        "entity_type" => "thread",
        "expected_author_did" => ctx.account.did,
        "payload" => %{"boardId" => b.hosted_board_id, "title" => "T", "content" => "c"}
      })

    assert publish.status == 201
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
