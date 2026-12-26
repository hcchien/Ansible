defmodule AnsibleRelay.LegacyContentMigrationTest do
  use ExUnit.Case, async: false
  alias AnsibleRelay.{Repo, OpStore, IdentityCache, HostedCustody, LegacyContentMigration}
  alias AnsibleRelay.Db.{HostedContent, ForumHostBoard, ForumHostModerationAction}
  alias AnsibleRelay.ReadModel.Queries

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    {public, private} = :crypto.generate_key(:eddsa, :ed25519)
    did = "did:key:legacy-migration-#{System.unique_integer([:positive])}"
    IdentityCache.put(did, Base.encode16(public, case: :lower), "migration-fixture")
    %{did: did, private: private}
  end

  defp append(ctx, type, id, payload, opts \\ []) do
    op = %{
      op_id: "legacy-#{System.unique_integer([:positive])}",
      author_did: ctx.did,
      entity_type: type,
      entity_id: id,
      op_type: opts[:action] || "insert",
      payload:
        if(opts[:json], do: Jason.encode!(payload), else: Base.encode64(Jason.encode!(payload))),
      received_at: "2026-09-14T00:00:00Z"
    }

    signature =
      :crypto.sign(:eddsa, :none, HostedCustody.canonical_op_signing_payload(op), [
        ctx.private,
        :ed25519
      ])
      |> Base.encode16(case: :lower)

    op = Map.put(op, :signature, if(opts[:corrupt], do: "invalid", else: signature))
    assert {:ok, _} = OpStore.append(op)
    op
  end

  defp migrate do
    assert {:ok, dry} = LegacyContentMigration.run()

    assert {:ok, applied} =
             LegacyContentMigration.run(apply: true, expected_fingerprint: dry.fingerprint)

    assert applied.inserted == dry.eligible
    applied
  end

  defp board do
    Repo.insert!(%ForumHostBoard{
      hosted_board_id: "migration-board",
      slug: "migration-board",
      canonical_board_uri: "https://relay.example/boards/migration",
      title: "Legacy board",
      content_visibility: "public",
      access_policy: %{"read" => %{"requirement" => "public"}}
    })
  end

  test "dry-run, signed partial revision, exact provenance, original time and idempotence", ctx do
    append(
      ctx,
      "note",
      "note",
      %{
        "visibility" => "public",
        "title" => "First",
        "body" => "Original",
        "createdAt" => "2026-08-01T00:00:00Z"
      },
      json: true
    )

    last = append(ctx, "note", "note", %{"body" => "Edited"}, action: "update")
    assert {:ok, dry} = LegacyContentMigration.run()
    assert dry.eligible == 1
    assert Repo.aggregate(HostedContent, :count) == 0

    assert {:ok, applied} =
             LegacyContentMigration.run(apply: true, expected_fingerprint: dry.fingerprint)

    assert applied.inserted == 1
    row = Repo.get_by!(HostedContent, entity_id: "note")
    assert row.author_did == ctx.did
    assert row.created_at == ~U[2026-08-01 00:00:00.000000Z]
    assert row.revision == 2
    assert row.payload["title"] == "First"
    assert row.payload["content"] == "Edited"
    assert row.signature == last.signature
    assert row.signed_document["payload"] == last.payload
    assert row.signature_format == LegacyContentMigration.signature_format()
    assert %{items: [item]} = Queries.explore()
    assert item.content_provenance == "legacy_derived_payload"
    assert item.payload["content"] == "Edited"
    assert {:ok, again} = LegacyContentMigration.run()
    assert again.eligible == 0
    assert again.skipped.already_present == 1
    assert Repo.aggregate(HostedContent, :count) == 1
  end

  test "private, followers, unlisted, encrypted, deleted and invalid signatures stay out", ctx do
    for visibility <- ~w(private followers unlisted) do
      append(ctx, "note", visibility, %{"visibility" => visibility, "body" => "Hidden"})
    end

    append(ctx, "note", "encrypted", %{"visibility" => "public", "encrypted" => true})
    append(ctx, "note", "deleted", %{"visibility" => "public", "body" => "Deleted"})
    append(ctx, "note", "deleted", %{}, action: "delete")

    append(ctx, "note", "bad-proof", %{"visibility" => "public", "body" => "Forged"},
      corrupt: true
    )

    append(ctx, "thread", "unknown-board", %{"boardId" => "missing", "title" => "Unknown"})
    append(ctx, "murmur", "safe", %{"visibility" => "public", "body" => "Visible"})
    summary = migrate()
    assert summary.inserted == 1
    assert summary.skipped.invalid_signature == 1
    assert summary.skipped.deleted == 1
    assert Enum.map(Queries.explore().items, & &1.entity_id) == ["safe"]
  end

  test "composite board IDs and replies migrate, later board restrictions hide all copies", ctx do
    b = board()
    local_id = "1785979771777_#{b.board_id}"
    append(ctx, "thread", "thread", %{"boardId" => local_id, "title" => "Old discussion"})

    append(ctx, "post", "reply", %{
      "boardId" => local_id,
      "threadId" => "thread",
      "content" => "Reply"
    })

    append(ctx, "comment", "comment", %{"threadId" => "thread", "content" => "Comment"})
    assert migrate().inserted == 3
    assert length(Queries.board_feed(b.hosted_board_id).items) == 2

    assert [%{entity_type: "thread"}] =
             Queries.board_feed(b.hosted_board_id,
               include_engagement: false,
               content_only: true,
               roots_only: true
             ).items

    assert length(Queries.thread_feed("thread").items) == 3
    row = Repo.get_by!(HostedContent, entity_id: "thread")
    assert row.board_id == to_string(b.board_id)
    assert row.payload["boardId"] == local_id

    Repo.update!(
      Ecto.Changeset.change(b, access_policy: %{"read" => %{"requirement" => "credential"}})
    )

    assert Queries.explore().items == []
    assert Queries.board_feed(b.hosted_board_id).items == []
    assert Queries.thread_feed("thread").items == []
    assert Queries.search("Old").posts == []
  end

  test "later source privacy change or deletion cannot leave a public adopted copy", ctx do
    append(ctx, "note", "private-later", %{"visibility" => "public", "body" => "Public"})
    append(ctx, "note", "delete-later", %{"visibility" => "public", "body" => "Public"})
    assert migrate().inserted == 2
    append(ctx, "note", "private-later", %{"visibility" => "private"}, action: "update")
    append(ctx, "note", "delete-later", %{}, action: "delete")
    assert Queries.explore().items == []
    assert Queries.content("note", "private-later") == nil
    assert Queries.for_authors([ctx.did]).items == []
  end

  test "parent deletion hides imported replies even when their own op is unchanged", ctx do
    b = board()
    append(ctx, "thread", "parent", %{"boardId" => b.hosted_board_id, "title" => "Thread"})

    append(ctx, "post", "child", %{
      "boardId" => b.hosted_board_id,
      "threadId" => "parent",
      "content" => "Reply"
    })

    assert migrate().inserted == 2
    append(ctx, "thread", "parent", %{}, action: "delete")
    assert Queries.explore().items == []
    assert Queries.thread_feed("parent").items == []
  end

  test "a changed dry-run snapshot aborts without any partial insertion", ctx do
    append(ctx, "murmur", "first", %{"visibility" => "public", "body" => "First"})
    assert {:ok, dry} = LegacyContentMigration.run()
    append(ctx, "murmur", "second", %{"visibility" => "public", "body" => "Second"})

    assert {:error, :dry_run_fingerprint_mismatch} =
             LegacyContentMigration.run(apply: true, expected_fingerprint: dry.fingerprint)

    assert Repo.aggregate(HostedContent, :count) == 0
    assert {:error, :dry_run_fingerprint_mismatch} = LegacyContentMigration.run(apply: true)
  end

  test "invalid earlier signatures cannot be laundered by a valid last partial edit", ctx do
    append(ctx, "note", "bad-history", %{"visibility" => "public", "body" => "Forged"},
      corrupt: true
    )

    append(ctx, "note", "bad-history", %{"title" => "Valid last edit"}, action: "update")
    summary = migrate()
    assert summary.inserted == 0
    assert summary.skipped.invalid_signature == 1
  end

  test "legacy snapshot honors changing WebAuthn revocations without a cached decision", ctx do
    id = :crypto.strong_rand_bytes(91)

    credential =
      Repo.insert!(%AnsibleRelay.Db.WebauthnCredential{
        credential_id: id,
        did: ctx.did,
        cose_key: <<1>>,
        transports: ["internal"]
      })

    append(ctx, "note", "web", %{
      "body" => "Body",
      "visibility" => "public",
      "web_author_proof" => %{"credential_id" => Base.url_encode64(id, padding: false)}
    })

    assert migrate().inserted == 1
    targets = [%{"entity_type" => "note", "entity_id" => "web"}]
    assert [%{entity_id: "web"}] = Queries.engagement(targets).items
    Repo.update!(Ecto.Changeset.change(credential, revoked_at: ~U[2026-09-13 00:00:00.000000Z]))
    assert Queries.engagement(targets).items == []
    assert Queries.explore().items == []
  end

  test "moderation after adoption still hides content", ctx do
    b = board()
    append(ctx, "thread", "moderated", %{"boardId" => b.hosted_board_id, "title" => "Thread"})
    assert migrate().inserted == 1

    Repo.insert!(%ForumHostModerationAction{
      action: "remove_post_from_board",
      target_ref: "moderated",
      board_id: b.hosted_board_id,
      moderator_did: ctx.did,
      reason_code: "spam"
    })

    assert Queries.explore().items == []
    assert Queries.content("thread", "moderated") == nil
    assert Queries.visible_content_rows(Repo.all(HostedContent)) == []
  end

  test "freezing a legacy identity does not leave its adopted publications visible", ctx do
    append(ctx, "note", "frozen", %{"visibility" => "public", "body" => "Previously public"})
    assert migrate().inserted == 1

    Repo.insert!(%AnsibleRelay.Db.IdentityAccountFreeze{
      did: ctx.did,
      reason: "veto",
      frozen_at: DateTime.utc_now()
    })

    assert Queries.explore().items == []
  end

  defp link_fixture(ctx) do
    append(ctx, "profile", "profile-#{ctx.did}", %{"handle" => "old.elix.cool"})
    append(ctx, "murmur", "link-idea", %{"visibility" => "public", "body" => "Idea"})

    append(ctx, "note", "link-note", %{
      "visibility" => "public",
      "body" => "Note",
      "createdAt" => "2026-09-01T12:34:56.123Z"
    })

    migrate()
    id = System.unique_integer([:positive])

    {:ok, account} =
      HostedCustody.register(%{
        handle: "link_#{id}",
        auth_method: "email",
        auth_subject: "link_#{id}@example.test"
      })

    opts = [
      source_dids: [ctx.did],
      source_handle: "old.elix.cool",
      target_did: account.did,
      target_handle: account.handle,
      consent_ref: "test-explicit-user-request"
    ]

    {account, opts}
  end

  defp apply_link(opts) do
    assert {:ok, dry} = LegacyContentMigration.link_account(opts)

    assert {:ok, applied} =
             LegacyContentMigration.link_account(
               opts ++
                 [apply: true, expected_fingerprint: dry.fingerprint]
             )

    applied
  end

  test "explicit account link preserves source proof, dates, target timeline and is idempotent",
       ctx do
    {account, opts} = link_fixture(ctx)
    original = Repo.get_by!(HostedContent, entity_id: "link-idea")
    op_count = Repo.aggregate(AnsibleRelay.Db.Op, :count)
    assert apply_link(opts).linked == 2
    linked = Repo.get_by!(HostedContent, entity_id: "link-idea")
    assert linked.author_did == account.did
    assert linked.author_handle == account.handle
    assert linked.created_at == original.created_at
    assert linked.sequence == original.sequence
    assert linked.payload == original.payload
    assert linked.revision == original.revision + 1
    source = linked.signed_document["legacy_source"]
    assert source["author_did"] == ctx.did
    assert source["signature"] == original.signature
    assert source["signed_document"] == original.signed_document

    assert AnsibleRelay.SigVerifier.verify_identity(
             "ed25519",
             account.public_key_hex,
             HostedCustody.canonical_publication(linked.signed_document),
             linked.signature
           )

    assert Repo.aggregate(AnsibleRelay.Db.Op, :count) == op_count
    assert Queries.for_authors([ctx.did]).items == []
    assert length(Queries.for_authors([account.did]).items) == 2

    assert Queries.content("murmur", "link-idea").content_provenance ==
             "legacy_linked_publication"

    assert apply_link(opts).linked == 0
    assert {:ok, %{already_linked: 2}} = LegacyContentMigration.link_account(opts)
  end

  test "link rejects identity mismatch and stale fingerprint without partial changes", ctx do
    {account, opts} = link_fixture(ctx)

    assert {:error, :target_account_mismatch} =
             LegacyContentMigration.link_account(Keyword.put(opts, :target_handle, "wrong"))

    assert {:error, :source_account_mismatch} =
             LegacyContentMigration.link_account(Keyword.put(opts, :source_handle, "wrong"))

    assert {:ok, dry} = LegacyContentMigration.link_account(opts)
    append(ctx, "murmur", "link-idea", %{"body" => "Changed"}, action: "update")

    assert {:error, :dry_run_fingerprint_mismatch} =
             LegacyContentMigration.link_account(
               opts ++ [apply: true, expected_fingerprint: dry.fingerprint]
             )

    assert Queries.for_authors([account.did]).items == []
    assert Repo.get_by!(HostedContent, entity_id: "link-note").author_did == ctx.did
  end

  test "linked sources still enforce privacy, deletion, parent and board restrictions", ctx do
    {account, opts} = link_fixture(ctx)
    b = board()
    append(ctx, "thread", "link-thread", %{"boardId" => b.hosted_board_id, "title" => "Thread"})

    append(ctx, "post", "link-reply", %{
      "boardId" => b.hosted_board_id,
      "threadId" => "link-thread",
      "content" => "Reply"
    })

    migrate()
    assert apply_link(opts).linked == 4
    roots = Queries.for_authors([account.did]).items
    assert Enum.sort(Enum.map(roots, & &1.entity_id)) == ~w(link-idea link-note link-thread)
    assert Enum.any?(Queries.thread_feed("link-thread").items, &(&1.entity_id == "link-reply"))

    Repo.update!(
      Ecto.Changeset.change(b, access_policy: %{"read" => %{"requirement" => "credential"}})
    )

    assert Queries.board_feed(b.hosted_board_id).items == []
    append(ctx, "note", "link-note", %{"visibility" => "private"}, action: "update")
    append(ctx, "murmur", "link-idea", %{}, action: "delete")
    assert Queries.for_authors([account.did]).items == []

    Repo.update!(
      Ecto.Changeset.change(b, access_policy: %{"read" => %{"requirement" => "public"}})
    )

    append(ctx, "thread", "link-thread", %{}, action: "delete")
    assert Queries.thread_feed("link-thread").items == []
  end

  test "linked snapshot rejects tampering and uses current target qualification", ctx do
    {account, opts} = link_fixture(ctx)
    {:ok, _} = AnsibleRelay.HostedQualifications.grant(account.did, "oauth_google", 1)
    apply_link(opts)
    assert Queries.content("murmur", "link-idea").trust_tier == 1

    assert Enum.find(
             Queries.visible_content_rows(Repo.all(HostedContent)),
             &(&1.entity_id == "link-idea")
           ).trust_tier == 1

    {:ok, _} = AnsibleRelay.HostedQualifications.clear(account.did)
    assert Queries.content("murmur", "link-idea").trust_tier == 0

    assert Enum.find(
             Queries.visible_content_rows(Repo.all(HostedContent)),
             &(&1.entity_id == "link-idea")
           ).trust_tier == 0

    row = Repo.get_by!(HostedContent, entity_id: "link-idea")
    doc = put_in(row.signed_document, ["legacy_source", "author_did"], account.did)
    Repo.update!(Ecto.Changeset.change(row, signed_document: doc))
    assert Queries.content("murmur", "link-idea") == nil
    row = Repo.get_by!(HostedContent, entity_id: "link-note")
    Repo.update!(Ecto.Changeset.change(row, signature: "invalid"))
    assert Queries.content("note", "link-note") == nil
    assert Queries.visible_content_rows(Repo.all(HostedContent)) == []
  end

  test "target can make ordinary V3 edit while another account cannot", ctx do
    {account, opts} = link_fixture(ctx)
    apply_link(opts)
    id = System.unique_integer([:positive])

    {:ok, other} =
      HostedCustody.register(%{
        handle: "other_#{id}",
        auth_method: "email",
        auth_subject: "other_#{id}@example.test"
      })

    params = %{
      "entity_type" => "murmur",
      "entity_id" => "link-idea",
      "action" => "update",
      "payload" => %{"content" => "New V3 version"}
    }

    conn = Plug.Test.conn(:post, "/api/v3/content")
    assert {:error, _} = AnsibleRelay.HostedContentStore.write(conn, other, params)
    assert {:ok, edited} = AnsibleRelay.HostedContentStore.write(conn, account, params)
    assert edited.author_did == account.did
    assert edited.payload["content"] == "New V3 version"

    assert Queries.content("murmur", "link-idea").content_provenance ==
             "signed_current_publication"
  end

  test "one atomic link includes both pinned historical DIDs and excludes unrelated authors",
       ctx do
    {account, opts} = link_fixture(ctx)
    {public, private} = :crypto.generate_key(:eddsa, :ed25519)
    second = %{did: "did:key:second-#{System.unique_integer([:positive])}", private: private}
    IdentityCache.put(second.did, Base.encode16(public, case: :lower), "migration-second-fixture")
    append(second, "profile", "second-profile", %{"handle" => "old.elix.cool"})
    append(second, "note", "second-note", %{"visibility" => "public", "body" => "Second DID"})
    migrate()
    opts = Keyword.put(opts, :source_dids, [ctx.did, second.did])
    assert apply_link(opts).linked == 3
    assert length(Queries.for_authors([account.did]).items) == 3

    assert Repo.get_by!(HostedContent, entity_id: "second-note").signed_document["legacy_source"][
             "author_did"
           ] == second.did

    assert apply_link(opts).already_linked == 3
  end

  test "page validation batches legacy source and history lookups", ctx do
    for i <- 1..12,
        do: append(ctx, "note", "batch-#{i}", %{"visibility" => "public", "body" => "Body #{i}"})

    assert migrate().inserted == 12
    parent = self()
    id = "legacy-batch-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      id,
      [:ansible_relay, :repo, :query],
      fn _, _, meta, _ -> send(parent, {:batch_sql, meta.query}) end,
      nil
    )

    try do
      assert length(Queries.explore(include_engagement: false).items) == 12
      queries = collect_batch_queries([])

      source_reads =
        Enum.filter(
          queries,
          &(String.contains?(&1, "FROM \"relay_read_items\"") and
              String.contains?(&1, "WHERE r.entity_id = ANY"))
        )

      assert length(source_reads) == 1
      history_reads = Enum.filter(queries, &String.contains?(&1, "row_number() OVER"))
      assert length(history_reads) == 1
    after
      :telemetry.detach(id)
    end

    append(ctx, "note", "batch-1", %{"visibility" => "private"}, action: "update")
    assert length(Queries.explore(include_engagement: false).items) == 11
  end

  test "legacy explore and engagement retain visibility and bounded SQL per page", ctx do
    for i <- 1..50 do
      append(ctx, "note", "perf-#{i}", %{"visibility" => "public", "body" => "Body #{i}"})
      append(ctx, "comment", "reply-#{i}", %{"targetId" => "perf-#{i}", "body" => "Reply"})
    end

    assert migrate().inserted == 100

    {:ok, reader} =
      HostedCustody.register(%{
        handle: "legacy_perf",
        auth_method: "email",
        auth_subject: "legacy-perf@example.test"
      })

    {:ok, session} = HostedCustody.create_session(reader, "ios", "test")

    Repo.insert_all("private_author_subscriptions", [
      %{account_id: Ecto.UUID.dump!(reader.id), author_did: ctx.did}
    ])

    id = make_ref()

    :telemetry.attach(
      id,
      [:ansible_relay, :repo, :query],
      fn _, _, meta, pid ->
        if self() == pid, do: send(pid, {:batch_sql, elem(meta.result, 1).command})
      end,
      self()
    )

    on_exit(fn -> :telemetry.detach(id) end)

    costs =
      for limit <- [10, 50] do
        assert %{items: items} = Queries.explore(limit: limit, include_engagement: false)
        assert length(items) == limit
        reads = length(collect_batch_queries([]))

        targets =
          Enum.map(items, &%{"entity_type" => &1.entity_type, "entity_id" => &1.entity_id})

        result = Queries.engagement(targets)
        assert length(result.items) == limit
        assert Enum.all?(result.items, &(&1.comment_count == 1))
        statements = collect_batch_queries([])
        assert Enum.all?(statements, &(&1 == :select))
        counts = length(statements)
        {:ok, %{account: account}} = HostedCustody.read_session(session.token)

        assert Queries.personal_home(account, limit: limit, include_engagement: false).items ==
                 items

        home = collect_batch_queries([])
        assert Enum.all?(home, &(&1 == :select))
        {reads, counts, length(home)}
      end

    assert [{reads, counts, home}, {reads, counts, home}] = costs
    assert home + counts <= 5
    IO.puts("FEED legacy limits=10,50 home_sql=#{home} engagement_sql=#{counts}")
    assert reads <= 20
    assert counts <= 2

    append(ctx, "comment", "reply-1", %{}, action: "delete")
    collect_batch_queries([])

    assert [%{comment_count: 0}] =
             Queries.engagement([%{"entity_type" => "note", "entity_id" => "perf-1"}]).items

    recheck = collect_batch_queries([])
    assert Enum.all?(recheck, &(&1 == :select))
    assert length(recheck) <= counts + 1
    IO.puts("FEED legacy deleted-child engagement_sql=#{length(recheck)}")
  end

  test "a mixed page keeps native board policy checks independent of the old author", ctx do
    b = board()
    append(ctx, "note", "personal", %{"visibility" => "public", "body" => "Earlier"})
    assert migrate().inserted == 1

    {:ok, reader} =
      HostedCustody.register(%{
        handle: "mixed_reader",
        auth_method: "email",
        auth_subject: "mixed-reader@example.test"
      })

    {:ok, author} =
      HostedCustody.register(%{
        handle: "mixed_writer",
        auth_method: "email",
        auth_subject: "mixed-writer@example.test"
      })

    {:ok, _} =
      AnsibleRelay.HostedContentStore.write(nil, author, %{
        "entity_type" => "note",
        "entity_id" => "new",
        "payload" => %{"content" => "Now"}
      })

    native = Repo.get_by!(HostedContent, entity_id: "new")
    Repo.update!(Ecto.Changeset.change(native, board_id: b.hosted_board_id))

    Repo.insert_all(
      "private_author_subscriptions",
      for(
        did <- [ctx.did, author.did],
        do: %{account_id: Ecto.UUID.dump!(reader.id), author_did: did}
      )
    )

    home = fn ->
      Queries.personal_home(reader, include_engagement: false).items |> Enum.map(& &1.entity_id)
    end

    targets = for id <- ["new", "personal"], do: %{"entity_type" => "note", "entity_id" => id}
    assert home.() == ["new", "personal"]
    assert length(Queries.engagement(targets).items) == 2

    Repo.update!(
      Ecto.Changeset.change(b, access_policy: %{"read" => %{"requirement" => "credential"}})
    )

    assert home.() == ["personal"]
    assert [%{entity_id: "personal"}] = Queries.engagement(targets).items
    append(ctx, "note", "personal", %{}, action: "delete")
    assert home.() == []
    assert Queries.engagement(targets).items == []
  end

  defp collect_batch_queries(acc) do
    receive do
      {:batch_sql, query} -> collect_batch_queries([query | acc])
    after
      0 -> acc
    end
  end
end
