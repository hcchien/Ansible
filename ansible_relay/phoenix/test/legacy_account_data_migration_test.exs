defmodule AnsibleRelay.LegacyAccountDataMigrationTest do
  use ExUnit.Case, async: false
  import Ecto.Query

  alias AnsibleRelay.{
    Repo,
    IdentityCache,
    OpStore,
    HostedCustody,
    HostedContentStore,
    LegacyContentMigration,
    LegacyAccountDataMigration,
    LegacyFollowTargets,
    SigVerifier
  }

  alias AnsibleRelay.Db.{HostedContent, LegacyAccountMapping, ReadFollowEdge, Op, ForumHostBoard}
  alias AnsibleRelay.ReadModel.Queries

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    source = source("old.elix.cool")
    target = account()
    opts = [v2_handle: "old.elix.cool", v3_id: target.did, consent_ref: "explicit-test-request"]
    %{source: source, target: target, opts: opts}
  end

  defp source(handle) do
    {public, private} = :crypto.generate_key(:eddsa, :ed25519)
    did = "did:key:mapping-#{System.unique_integer([:positive])}"
    IdentityCache.put(did, Base.encode16(public, case: :lower), "mapping-fixture-#{did}")
    source = %{did: did, private: private}
    append(source, "profile", "profile-#{did}", %{"handle" => handle})
    source
  end

  defp account do
    id = System.unique_integer([:positive])

    {:ok, account} =
      HostedCustody.register(%{
        handle: "map_#{id}",
        auth_method: "email",
        auth_subject: "map_#{id}@example.test"
      })

    account
  end

  defp append(source, type, id, payload, opts \\ []) do
    op = %{
      op_id: "map-#{System.unique_integer([:positive])}",
      author_did: source.did,
      entity_type: type,
      entity_id: id,
      op_type: opts[:action] || "insert",
      payload: Base.encode64(Jason.encode!(payload)),
      received_at: "2026-09-01T01:02:03Z"
    }

    signature =
      :crypto.sign(:eddsa, :none, HostedCustody.canonical_op_signing_payload(op), [
        source.private,
        :ed25519
      ])
      |> Base.encode16(case: :lower)

    op = Map.put(op, :signature, if(opts[:corrupt], do: "bad", else: signature))
    assert {:ok, _} = OpStore.append(op)
    op
  end

  defp apply_mapping(opts) do
    assert {:ok, dry} = LegacyAccountDataMigration.run(opts)
    assert dry.mode == "dry_run"

    assert {:ok, applied} =
             LegacyAccountDataMigration.run(
               opts ++
                 [apply: true, expected_fingerprint: dry.fingerprint]
             )

    applied
  end

  defp discussion(source) do
    id = "board-#{System.unique_integer([:positive])}"

    board =
      Repo.insert!(%ForumHostBoard{
        hosted_board_id: id,
        slug: id,
        canonical_board_uri: "https://example.test/boards/#{id}",
        title: "Mapping",
        content_visibility: "public",
        access_policy: %{"read" => %{"requirement" => "public"}}
      })

    append(source, "thread", "thread", %{"boardId" => id, "title" => "Thread"})
    append(source, "post", "reply", %{"threadId" => "thread", "content" => "Reply"})
    board
  end

  defp write(account, type, id, action, payload \\ %{}) do
    HostedContentStore.write(nil, account, %{
      "entity_type" => type,
      "entity_id" => id,
      "action" => action,
      "payload" => payload
    })
  end

  defp edge?(follower, target),
    do: Repo.get_by(ReadFollowEdge, follower_did: follower, author_did: target) != nil

  defp signature_valid?(row) do
    SigVerifier.verify_identity(
      "ed25519",
      row.public_key_hex,
      HostedCustody.canonical_publication(row.signed_document),
      row.signature
    )
  end

  test "one call adopts all supported public content and links reactions to the V3 owner", ctx do
    discussion(ctx.source)
    append(ctx.source, "murmur", "idea", %{"visibility" => "public", "body" => "Idea"})

    append(ctx.source, "note", "note", %{
      "visibility" => "public",
      "body" => "Note",
      "createdAt" => "2026-09-01T12:34:56.123Z"
    })

    append(ctx.source, "comment", "comment", %{"targetId" => "note", "content" => "Comment"})

    append(ctx.source, "context_note", "context", %{
      "visibility" => "public",
      "targetEntityId" => "thread",
      "content" => "Context"
    })

    append(ctx.source, "reaction", "reaction", %{
      "targetType" => "post",
      "targetId" => "reply",
      "reactionType" => "heart"
    })

    original_ops = Repo.all(from(o in Op, order_by: o.id))
    assert {:ok, dry} = LegacyAccountDataMigration.run(ctx.opts)
    assert Repo.aggregate(HostedContent, :count) == 0
    assert Repo.aggregate(LegacyAccountMapping, :count) == 0

    assert dry.publications == %{
             "thread" => 1,
             "post" => 1,
             "murmur" => 1,
             "note" => 1,
             "comment" => 1,
             "context_note" => 1,
             "reaction" => 1
           }

    assert dry.outside_scope == %{"profile" => 1}
    applied = apply_mapping(ctx.opts)
    assert applied.publications == dry.publications
    assert Repo.all(from(o in Op, order_by: o.id)) == original_ops

    for row <- Repo.all(HostedContent) do
      assert row.author_did == ctx.target.did
      assert row.author_handle == ctx.target.handle
      assert signature_valid?(row)
      assert LegacyContentMigration.current_item(row) != nil
      assert row.signed_document["legacy_source"]["author_did"] == ctx.source.did
    end

    reaction = Repo.get_by!(HostedContent, entity_id: "reaction")
    assert reaction.thread_id == "thread"
    assert "reaction" in Enum.map(Queries.thread_feed("thread").items, & &1.entity_id)
    assert {:ok, %{mode: "already_completed"}} = LegacyAccountDataMigration.run(ctx.opts)
    assert Repo.aggregate(HostedContent, :count) == 7
  end

  test "multiple source DIDs resolve from handle and a target account UUID is accepted", ctx do
    second = source("old.elix.cool")
    stranger = source("unrelated.elix.cool")

    for {source, id} <- [{ctx.source, "one"}, {second, "two"}, {stranger, "other"}] do
      append(source, "note", id, %{"visibility" => "public", "body" => id})
    end

    opts = Keyword.put(ctx.opts, :v3_id, ctx.target.id)
    applied = apply_mapping(opts)
    assert applied.source_dids == Enum.sort([ctx.source.did, second.did])
    assert applied.publications == %{"note" => 2}
    assert Repo.get_by(HostedContent, entity_id: "other") == nil
    assert Repo.aggregate(LegacyAccountMapping, :count) == 2
  end

  test "outgoing and incoming follows migrate, original third-party signatures remain unchanged",
       ctx do
    other = source("other.elix.cool")
    follower = account()
    append(ctx.source, "follow", other.did, %{"targetDid" => other.did})
    append(other, "follow", ctx.source.did, %{"targetDid" => ctx.source.did})
    assert {:ok, original} = write(follower, "follow", ctx.source.did, "insert")
    applied = apply_mapping(ctx.opts)
    assert applied.outgoing_follows == 1
    assert edge?(ctx.target.did, other.did)
    assert edge?(other.did, ctx.target.did)
    assert edge?(follower.did, ctx.target.did)
    refute edge?(follower.did, ctx.source.did)
    assert Repo.get!(HostedContent, original.sequence).signed_document == original.signed_document
    imported = HostedContentStore.get("follow", other.did, ctx.target.did)
    assert signature_valid?(imported)
    assert imported.signed_document["legacy_source"]["type"] == "elix.legacy-follow-link.v1"

    # Third-party ownership remains theirs. Both old and new target DIDs work.
    assert {:ok, _} = write(follower, "follow", ctx.target.did, "delete")
    refute edge?(follower.did, ctx.target.did)
    assert {:ok, _} = write(follower, "follow", ctx.source.did, "insert")
    assert edge?(follower.did, ctx.target.did)
    assert {:ok, _} = write(follower, "follow", ctx.source.did, "delete")
    refute edge?(follower.did, ctx.target.did)
    assert LegacyFollowTargets.canonical(ctx.source.did) == ctx.target.did
    assert LegacyFollowTargets.canonical(other.did) == other.did
  end

  test "same followed DID keeps distinct authors and a later legacy unfollow uses target alias",
       ctx do
    one = source("one.elix.cool")
    two = source("two.elix.cool")
    append(one, "follow", ctx.source.did, %{"targetDid" => ctx.source.did})
    append(two, "follow", ctx.source.did, %{"targetDid" => ctx.source.did})
    apply_mapping(ctx.opts)
    assert edge?(one.did, ctx.target.did)
    assert edge?(two.did, ctx.target.did)
    deleted = append(one, "follow", ctx.source.did, %{}, action: "delete")
    assert :ok = AnsibleRelay.ReadModel.Projector.project_op(deleted, 1000)
    refute edge?(one.did, ctx.target.did)
    assert edge?(two.did, ctx.target.did)
  end

  test "V3 unfollow wins and completion never replays old state after subsequent actions", ctx do
    other = account()
    append(ctx.source, "follow", other.did, %{"targetDid" => other.did})
    assert {:ok, _} = write(ctx.target, "follow", other.did, "insert")
    assert {:ok, _} = write(ctx.target, "follow", other.did, "delete")
    assert apply_mapping(ctx.opts).outgoing_follows == 0
    refute edge?(ctx.target.did, other.did)
    assert {:ok, _} = write(ctx.target, "follow", other.did, "insert")
    assert {:ok, _} = write(ctx.target, "follow", other.did, "delete")
    assert {:ok, %{mode: "already_completed"}} = LegacyAccountDataMigration.run(ctx.opts)
    refute edge?(ctx.target.did, other.did)
  end

  test "latest V2 reaction wins across old DIDs, a latest deletion suppresses older selections",
       ctx do
    discussion(ctx.source)
    second = source("old.elix.cool")

    append(ctx.source, "reaction", "old", %{
      "targetType" => "post",
      "targetId" => "reply",
      "reactionType" => "heart"
    })

    append(second, "reaction", "new", %{
      "targetType" => "post",
      "targetId" => "reply",
      "reactionType" => "happy"
    })

    append(ctx.source, "reaction", "removed", %{
      "targetType" => "thread",
      "targetId" => "thread",
      "reactionType" => "thumbsUp"
    })

    append(ctx.source, "reaction", "removed", %{}, action: "delete")
    summary = apply_mapping(ctx.opts)
    assert summary.publications["reaction"] == 1
    assert Repo.get_by!(HostedContent, entity_id: "new").payload["reactionType"] == "happy"
    assert Repo.get_by(HostedContent, entity_id: "old") == nil
    assert Repo.get_by(HostedContent, entity_id: "removed") == nil
  end

  test "V3 reaction and unidentified tombstone never get overwritten by legacy choices", ctx do
    discussion(ctx.source)
    assert {:ok, dry} = LegacyContentMigration.run()

    assert {:ok, _} =
             LegacyContentMigration.run(apply: true, expected_fingerprint: dry.fingerprint)

    append(ctx.source, "reaction", "old", %{
      "targetType" => "post",
      "targetId" => "reply",
      "reactionType" => "heart"
    })

    assert {:ok, _} =
             write(ctx.target, "reaction", "native", "insert", %{
               "targetType" => "post",
               "targetId" => "reply",
               "reactionType" => "happy"
             })

    assert {:ok, dry} = LegacyAccountDataMigration.run(ctx.opts)
    assert dry.skipped["existing_v3_reaction"] == 1
    assert {:ok, _} = write(ctx.target, "reaction", "native", "delete")
    summary = apply_mapping(ctx.opts)
    assert summary.skipped["v3_reaction_tombstone_unknown_target"] == 1
    assert Repo.get_by(HostedContent, entity_id: "old") == nil
    assert Repo.get_by!(HostedContent, entity_id: "native").deleted
  end

  test "V2 reaction UI categories resolve ideas, notes and comments without changing signed payload",
       ctx do
    for type <- ~w(murmur note) do
      append(ctx.source, type, type, %{"visibility" => "public", "body" => "Text"})

      append(ctx.source, "comment", "comment-#{type}", %{"targetId" => type, "content" => "Reply"})

      append(ctx.source, "reaction", "r-#{type}", %{
        "targetType" => "thread",
        "targetId" => type,
        "reactionType" => "heart"
      })

      append(ctx.source, "reaction", "rc-#{type}", %{
        "targetType" => "post",
        "targetId" => "comment-#{type}",
        "reactionType" => "heart"
      })
    end

    for id <- ~w(missing-one missing-two) do
      append(ctx.source, "reaction", id, %{"reactionType" => "heart"})
    end

    result = apply_mapping(ctx.opts)
    assert result.publications["reaction"] == 4
    assert result.skipped["reaction_missing_target_metadata"] == 2

    for type <- ~w(murmur note), id <- ["r-#{type}", "rc-#{type}"] do
      row = Repo.get_by!(HostedContent, entity_id: id)
      assert row.thread_id == type
      assert signature_valid?(row)
      assert LegacyContentMigration.current_item(row) != nil
      assert id in Enum.map(Queries.thread_feed(type).items, & &1.entity_id)
    end
  end

  test "V2 federated follow and unfollow retain their visibility and signed evidence", ctx do
    other = source("other.elix.cool")
    removed = source("removed.elix.cool")

    for did <- [other.did, removed.did] do
      append(ctx.source, "follow", did, %{
        "targetDid" => did,
        "visibility" => "federated",
        "state" => "requested"
      })
    end

    append(
      ctx.source,
      "follow",
      removed.did,
      %{"targetDid" => removed.did, "visibility" => "federated"},
      action: "delete"
    )

    append(other, "follow", ctx.source.did, %{
      "targetDid" => ctx.source.did,
      "visibility" => "federated"
    })

    for visibility <- ~w(private unlisted followers) do
      append(ctx.source, "follow", "did:key:#{visibility}", %{"visibility" => visibility})
    end

    result = apply_mapping(ctx.opts)
    assert result.outgoing_follows == 2
    assert result.skipped["invalid_or_private_follow"] == 3
    assert edge?(ctx.target.did, other.did)
    assert edge?(other.did, ctx.target.did)
    refute edge?(ctx.target.did, removed.did)

    for did <- [other.did, removed.did] do
      row = HostedContentStore.get("follow", did, ctx.target.did)
      assert row.visibility == "federated"
      assert row.payload["visibility"] == "federated"
      assert signature_valid?(row)
    end

    assert HostedContentStore.get("follow", removed.did, ctx.target.did).deleted
  end

  test "private, invalid, deleted content and invalid follow history are excluded", ctx do
    for visibility <- ~w(private unlisted followers) do
      append(ctx.source, "note", visibility, %{"visibility" => visibility, "body" => "Hidden"})
    end

    append(ctx.source, "note", "bad", %{"visibility" => "public", "body" => "Bad"}, corrupt: true)
    append(ctx.source, "note", "deleted", %{"visibility" => "public", "body" => "Old"})
    append(ctx.source, "note", "deleted", %{}, action: "delete")
    other = source("other.elix.cool")
    append(ctx.source, "follow", other.did, %{"targetDid" => other.did}, corrupt: true)
    append(ctx.source, "follow", other.did, %{"targetDid" => other.did}, action: "update")
    summary = apply_mapping(ctx.opts)
    assert summary.publications == %{}
    assert summary.skipped["invalid_or_private_follow"] == 1
    refute edge?(ctx.target.did, other.did)
    assert Repo.aggregate(HostedContent, :count) == 0
  end

  test "stale fingerprint aborts all data and mapping writes", ctx do
    append(ctx.source, "note", "one", %{"visibility" => "public", "body" => "One"})
    assert {:ok, dry} = LegacyAccountDataMigration.run(ctx.opts)
    append(ctx.source, "follow", "did:key:someone", %{})

    assert {:error, :dry_run_fingerprint_mismatch} =
             LegacyAccountDataMigration.run(
               ctx.opts ++ [apply: true, expected_fingerprint: dry.fingerprint]
             )

    assert Repo.aggregate(HostedContent, :count) == 0
    assert Repo.aggregate(LegacyAccountMapping, :count) == 0

    assert {:error, :dry_run_fingerprint_mismatch} =
             LegacyAccountDataMigration.run(ctx.opts ++ [apply: true])
  end

  test "mapping cannot be reassigned and missing handle/consent fail closed", ctx do
    assert {:error, :source_handle_not_found} =
             LegacyAccountDataMigration.run(
               Keyword.put(ctx.opts, :v2_handle, "missing.elix.cool")
             )

    assert {:error, :consent_reference_required} =
             LegacyAccountDataMigration.run(Keyword.delete(ctx.opts, :consent_ref))

    apply_mapping(ctx.opts)
    other = account()

    assert {:error, :mapping_conflict} =
             LegacyAccountDataMigration.run(Keyword.put(ctx.opts, :v3_id, other.did))
  end

  test "new source with the same handle cannot silently extend a completed mapping", ctx do
    apply_mapping(ctx.opts)
    source("old.elix.cool")
    assert {:error, :completed_mapping_differs} = LegacyAccountDataMigration.run(ctx.opts)
  end

  test "prior public-content linking and subsequent native edits are preserved", ctx do
    append(ctx.source, "note", "note", %{"visibility" => "public", "body" => "Old"})
    assert {:ok, dry} = LegacyContentMigration.run()

    assert {:ok, _} =
             LegacyContentMigration.run(apply: true, expected_fingerprint: dry.fingerprint)

    opts = [
      source_dids: [ctx.source.did],
      source_handle: "old.elix.cool",
      target_did: ctx.target.did,
      target_handle: ctx.target.handle,
      consent_ref: "prior-request"
    ]

    assert {:ok, dry} = LegacyContentMigration.link_account(opts)

    assert {:ok, _} =
             LegacyContentMigration.link_account(
               opts ++
                 [apply: true, expected_fingerprint: dry.fingerprint]
             )

    assert {:ok, edited} = write(ctx.target, "note", "note", "update", %{"content" => "V3 edit"})
    other = source("other.elix.cool")
    append(ctx.source, "follow", other.did, %{})
    summary = apply_mapping(ctx.opts)
    assert summary.publications == %{}
    assert summary.outgoing_follows == 1
    assert Repo.get!(HostedContent, edited.sequence).signed_document == edited.signed_document
  end

  test "reactions retain parent visibility guards after migration", ctx do
    board = discussion(ctx.source)

    append(ctx.source, "reaction", "react", %{
      "targetType" => "post",
      "targetId" => "reply",
      "reactionType" => "heart"
    })

    apply_mapping(ctx.opts)
    assert Queries.content("reaction", "react") != nil

    Repo.update!(
      Ecto.Changeset.change(board,
        access_policy: %{"read" => %{"requirement" => "credential"}}
      )
    )

    assert Queries.content("reaction", "react") == nil
  end

  test "native parent deletion hides a linked reaction even when the legacy parent stays public",
       ctx do
    discussion(ctx.source)

    append(ctx.source, "reaction", "react", %{
      "targetType" => "post",
      "targetId" => "reply",
      "reactionType" => "heart"
    })

    apply_mapping(ctx.opts)
    assert Queries.content("reaction", "react") != nil
    assert {:ok, _} = write(ctx.target, "post", "reply", "delete")
    assert Queries.content("reaction", "react") == nil
  end

  test "a previously mapped author's later V2 follow does not become their V3 action", ctx do
    other = source("other.elix.cool")
    other_target = account()

    apply_mapping(
      v2_handle: "other.elix.cool",
      v3_id: other_target.did,
      consent_ref: "other-explicit-request"
    )

    append(other, "follow", ctx.source.did, %{})
    apply_mapping(ctx.opts)
    assert edge?(other.did, ctx.target.did)
    refute edge?(other_target.did, ctx.target.did)
  end

  test "canonical V3 unfollow wins over a duplicate active incoming legacy target", ctx do
    follower = account()
    assert {:ok, _} = write(follower, "follow", ctx.target.did, "insert")
    assert {:ok, _} = write(follower, "follow", ctx.source.did, "insert")
    assert {:ok, deleted} = write(follower, "follow", ctx.target.did, "delete")
    apply_mapping(ctx.opts)
    refute edge?(follower.did, ctx.target.did)
    refute edge?(follower.did, ctx.source.did)

    assert HostedContentStore.get("follow", ctx.source.did, follower.did).sequence ==
             deleted.sequence

    assert {:ok, _} = write(follower, "follow", ctx.source.did, "insert")
    assert edge?(follower.did, ctx.target.did)
  end

  test "self follows introduced by merging two old DIDs are removed", ctx do
    second = source("old.elix.cool")
    append(ctx.source, "follow", second.did, %{})
    summary = apply_mapping(ctx.opts)
    assert summary.skipped["self_follow"] == 1
    assert summary.outgoing_follows == 0
    refute edge?(ctx.target.did, ctx.target.did)
  end

  test "signing failure rolls back the mapping receipt and adopted content together", ctx do
    append(ctx.source, "note", "note", %{"visibility" => "public", "body" => "Note"})
    assert {:ok, dry} = LegacyAccountDataMigration.run(ctx.opts)
    Repo.update!(Ecto.Changeset.change(ctx.target, encrypted_private_key: nil))

    assert {:error, :hosted_key_unavailable} =
             LegacyAccountDataMigration.run(
               ctx.opts ++
                 [apply: true, expected_fingerprint: dry.fingerprint]
             )

    assert Repo.aggregate(HostedContent, :count) == 0
    assert Repo.aggregate(LegacyAccountMapping, :count) == 0
  end

  test "incoming hosted follow from the initial V3 Op cutover retains its signed bytes", ctx do
    follower = account()
    assert {:ok, row} = write(follower, "follow", ctx.source.did, "insert")
    op_id = "prior-hosted-op"

    doc = %{
      "op_id" => op_id,
      "author_did" => follower.did,
      "entity_type" => "follow",
      "entity_id" => ctx.source.did,
      "op_type" => "insert",
      "payload" => Jason.encode!(row.payload)
    }

    assert {:ok, signature} = HostedCustody.sign_op(follower, doc)

    migrated =
      Repo.update!(
        Ecto.Changeset.change(row,
          publication_id: op_id,
          signature_format: "elix.op.v1",
          signed_document: doc,
          signature: signature
        )
      )

    apply_mapping(ctx.opts)
    assert edge?(follower.did, ctx.target.did)
    assert Repo.get!(HostedContent, row.sequence).signed_document == migrated.signed_document
    assert Repo.get!(HostedContent, row.sequence).signature == signature
    assert {:ok, _} = write(follower, "follow", ctx.target.did, "delete")
    refute edge?(follower.did, ctx.target.did)
  end
end
