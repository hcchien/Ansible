defmodule AnsibleRelay.V3DirectContentTest do
  use ExUnit.Case, async: false
  use Plug.Test
  import Ecto.Query
  alias AnsibleRelay.{Repo, HostedCustody, HostedContentStore, HostedQualifications, StagedDrafts}
  alias AnsibleRelay.Db.{HostedContent, Op, ReadFeedItem}
  alias AnsibleRelay.ForumHost.{Store, Polls}
  alias AnsibleRelay.Web.Router
  @opts Router.init([])

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    {account, token} = account()
    {other, other_token} = account()
    %{account: account, token: token, other: other, other_token: other_token}
  end

  defp account do
    id = System.unique_integer([:positive])

    {:ok, account} =
      HostedCustody.register(%{
        handle: "crud_#{id}",
        auth_method: "email",
        auth_subject: "crud-#{id}@example.test"
      })

    {:ok, session} = HostedCustody.create_session(account, "ios", "test")
    {account, session.token}
  end

  defp request(method, path, body, token \\ nil) do
    c =
      conn(method, path, Jason.encode!(body))
      |> put_req_header("content-type", "application/json")

    c = if token, do: put_req_header(c, "authorization", "Bearer " <> token), else: c
    Router.call(c, @opts)
  end

  defp create(token, type, id, payload) do
    request(
      :post,
      "/api/v3/content",
      %{"entity_type" => type, "entity_id" => id, "payload" => payload},
      token
    )
  end

  defp path(type, id), do: "/api/v3/content/#{type}/#{id}"
  defp body(conn), do: Jason.decode!(conn.resp_body)

  defp board(account, attrs \\ []) do
    {:ok, board} =
      Store.create_board(%{
        intent_id: Ecto.UUID.generate(),
        author_did: account.did,
        title: "CRUD #{System.unique_integer([:positive])}",
        description: "",
        tags: [],
        posting_policy: %{
          "min_post_tier" => if(attrs == [], do: 0, else: 2),
          "required_attributes" => attrs
        }
      })

    board
  end

  defp assert_signature(receipt) do
    assert receipt["signature_format"] == "elix.publication.v1"

    assert :crypto.verify(
             :eddsa,
             :none,
             HostedCustody.canonical_publication(receipt["signed_document"]),
             Base.decode16!(receipt["signature"], case: :mixed),
             [Base.decode16!(receipt["public_key_hex"], case: :mixed), :ed25519]
           )
  end

  test "CRUD signs current state, preserves creation order, and writes neither Ops nor projections",
       ctx do
    initial_ops = Repo.aggregate(Op, :count)
    initial_projection = Repo.aggregate(ReadFeedItem, :count)
    b = board(ctx.account)

    created =
      create(ctx.token, "thread", "crud-thread", %{
        "boardId" => b.hosted_board_id,
        "title" => "Original",
        "content" => "Body"
      })

    assert created.status == 201
    first = body(created)
    refute Map.has_key?(first, "op_id")
    assert_signature(first)

    assert body(request(:get, path("thread", "crud-thread"), %{}))["content"]["payload"]["title"] ==
             "Original"

    edited =
      request(
        :patch,
        path("thread", "crud-thread"),
        %{"payload" => %{"title" => "Edited"}, "expected_revision" => 1},
        ctx.token
      )

    assert edited.status == 200
    second = body(edited)
    assert second["revision"] == 2
    assert second["sequence"] == first["sequence"]
    assert second["publication_id"] != first["publication_id"]
    assert second["signed_document"]["payload"]["content"] == "Body"
    assert_signature(second)

    stale =
      request(
        :patch,
        path("thread", "crud-thread"),
        %{"payload" => %{"title" => "Stale"}, "expected_revision" => 1},
        ctx.token
      )

    assert stale.status == 409
    assert body(stale)["error"] == "revision_conflict"
    assert Repo.aggregate(HostedContent, :count) == 1

    deleted =
      request(
        :delete,
        path("thread", "crud-thread"),
        %{"expected_revision" => second["publication_id"]},
        ctx.token
      )

    assert deleted.status == 200
    assert body(deleted)["deleted"]
    assert body(deleted)["signed_document"]["payload"] == %{}
    assert_signature(body(deleted))
    assert request(:get, path("thread", "crud-thread"), %{}).status == 404

    assert body(request(:get, "/api/v1/board-feed?board_id=#{b.hosted_board_id}", %{}))["items"] ==
             []

    assert Repo.aggregate(Op, :count) == initial_ops
    assert Repo.aggregate(ReadFeedItem, :count) == initial_projection
  end

  test "ownership and duplicate IDs apply to every content type, including profile and notes",
       ctx do
    assert create(ctx.token, "note", "owner-note", %{"content" => "mine"}).status == 201

    assert create(ctx.other_token, "note", "owner-note", %{"content" => "overwrite"}).status ==
             403

    for method <- [:patch, :delete] do
      assert request(
               method,
               path("note", "owner-note"),
               %{"payload" => %{"content" => "other"}},
               ctx.other_token
             ).status == 403
    end

    assert create(ctx.token, "note", "owner-note", %{}).status == 409
    assert create(ctx.token, "profile", ctx.other.did, %{"name" => "impostor"}).status == 422
    assert create(ctx.token, "note", "private", %{"visibility" => "private"}).status == 422
    assert HostedContentStore.get("note", "private") == nil
    assert create(ctx.token, "post", "bad-context", %{"threadId" => ["bad"]}).status == 422
    assert request(:patch, path("note", "missing"), %{}, ctx.token).status == 404
  end

  test "replies inherit current board and remain restricted on partial updates", ctx do
    b = board(ctx.account, ["twn_citizen"])

    {:ok, _} =
      HostedQualifications.grant(ctx.account.did, "passport_nfc", 2,
        verified_attributes: ["twn_citizen"]
      )

    assert create(ctx.token, "thread", "qualified-thread", %{
             "boardId" => b.hosted_board_id,
             "title" => "Qualified"
           }).status == 201

    assert create(ctx.token, "post", "qualified-reply", %{
             "threadId" => "qualified-thread",
             "content" => "Reply"
           }).status == 201

    assert HostedContentStore.get("post", "qualified-reply").board_id == b.hosted_board_id

    {:ok, _} =
      HostedQualifications.invalidate(ctx.account.did, "passport_nfc", "revoked", "twn_citizen")

    assert request(
             :patch,
             path("post", "qualified-reply"),
             %{"payload" => %{"content" => "Changed"}},
             ctx.token
           ).status == 403

    assert create(ctx.other_token, "post", "bypass", %{
             "threadId" => "qualified-thread",
             "content" => "Bypass"
           }).status == 403

    assert create(ctx.token, "post", "missing-parent", %{
             "threadId" => "missing",
             "content" => "No"
           }).status == 422
  end

  test "personal content replies are signed, readable and reject deleted or ambiguous roots",
       ctx do
    for type <- ["note", "murmur"] do
      id = "personal-#{type}"
      assert create(ctx.token, type, id, %{"content" => "Public parent"}).status == 201

      reply =
        create(ctx.other_token, "post", "reply-#{type}", %{"threadId" => id, "content" => "Reply"})

      assert reply.status == 201
      assert_signature(body(reply))
      stored = HostedContentStore.get("post", "reply-#{type}")
      assert stored.thread_id == id
      assert is_nil(stored.board_id)
      assert ctx.account.did in HostedContentStore.reply_recipients(stored)
      feed = request(:get, "/api/v1/thread/#{id}", %{})
      assert feed.status == 200
      assert Enum.any?(body(feed)["items"], &(&1["entity_id"] == "reply-#{type}"))
      assert request(:delete, path(type, id), %{}, ctx.token).status == 200

      assert create(ctx.other_token, "post", "deleted-#{type}", %{
               "threadId" => id,
               "content" => "No"
             }).status == 422
    end
  end

  test "personal reply roots reject ambiguity and missing content", ctx do
    for type <- ["note", "murmur"] do
      assert create(ctx.token, type, "ambiguous-root", %{"content" => "Parent"}).status == 201
    end

    assert create(ctx.other_token, "post", "ambiguous-reply", %{
             "threadId" => "ambiguous-root",
             "content" => "No"
           }).status == 422

    assert create(ctx.other_token, "post", "missing-reply", %{
             "threadId" => "missing-root",
             "content" => "No"
           }).status == 422
  end

  test "follow targets are scoped to followers; reactions and poll reads use current content",
       ctx do
    {target, target_token} = account()

    for token <- [ctx.token, ctx.other_token] do
      assert create(token, "follow", target.did, %{"targetDid" => target.did}).status == 201
    end

    assert request(:delete, path("follow", target.did), %{}, ctx.token).status == 200

    assert Repo.aggregate(
             from(c in HostedContent, where: c.entity_type == "follow" and c.deleted == false),
             :count
           ) == 1

    assert create(ctx.token, "follow", target.did, %{}).status == 201

    b = board(ctx.account)
    poll = %{"options" => [%{"id" => "a", "label" => "A"}, %{"id" => "b", "label" => "B"}]}

    assert create(ctx.token, "thread", "poll-thread", %{
             "boardId" => b.hosted_board_id,
             "title" => "Poll",
             "poll" => poll
           }).status == 201

    assert {:ok, _} = Polls.results(b, "poll-thread")

    vote =
      request(
        :post,
        "/api/v3/boards/#{b.hosted_board_id}/polls/poll-thread/votes",
        %{"option_id" => "a"},
        target_token
      )

    assert vote.status == 201

    reaction = %{
      "targetType" => "thread",
      "targetId" => "poll-thread",
      "reactionType" => "thumbsUp"
    }

    assert create(ctx.other_token, "reaction", "react-one", reaction).status == 201
    assert create(ctx.other_token, "reaction", "react-two", reaction).status == 409
    assert request(:delete, path("reaction", "react-one"), %{}, ctx.other_token).status == 200
    assert create(ctx.other_token, "reaction", "react-two", reaction).status == 201
    assert Repo.aggregate(Op, :count) == 0
  end

  test "handoff rejects mismatched boards and expires without further reads", ctx do
    b = board(ctx.account)

    params = %{
      "staging_disclosed" => true,
      "board_id" => b.hosted_board_id,
      "entity_type" => "thread",
      "required_tier" => 2,
      "payload" => %{"title" => "short lived"}
    }

    assert {:error, :private_content} =
             StagedDrafts.create(ctx.account, put_in(params, ["payload", "boardId"], "other"))

    assert {:ok, pending} = StagedDrafts.create(ctx.account, params)
    assert {:error, :forbidden} = StagedDrafts.get_for_account(ctx.other, pending.handoff_id)
    assert {:error, :forbidden} = StagedDrafts.cancel(ctx.other, pending.handoff_id)
    assert :ok = StagedDrafts.cancel(ctx.account, pending.handoff_id)
    assert {:error, :not_found} = StagedDrafts.get_for_account(ctx.account, pending.handoff_id)
    assert {:ok, draft} = StagedDrafts.create(ctx.account, params)

    assert {:error, :tier_required} =
             StagedDrafts.publish_for_account(conn(:post, "/"), ctx.account, draft.handoff_id)

    Repo.update!(
      Ecto.Changeset.change(draft, expires_at: DateTime.add(DateTime.utc_now(), -1, :second))
    )

    # The application-wide timer must not outlive a test's SQL checkout.
    refute Enum.any?(Supervisor.which_children(AnsibleRelay.Supervisor), fn
             {StagedDrafts.Sweeper, pid, _, _} when is_pid(pid) -> true
             _ -> false
           end)

    sweeper = start_supervised!(StagedDrafts.Sweeper)
    # init queues the first purge before the supervisor returns the child.
    :sys.get_state(sweeper)
    assert {:error, :not_found} = StagedDrafts.get_for_account(ctx.account, draft.handoff_id)
  end

  test "handoff publication uses the same attribute gate and commits once without Ops", ctx do
    b = board(ctx.account, ["twn_citizen"])
    {:ok, _} = HostedQualifications.grant(ctx.account.did, "passport_nfc", 2)

    {:ok, draft} =
      StagedDrafts.create(ctx.account, %{
        "staging_disclosed" => true,
        "board_id" => b.hosted_board_id,
        "entity_type" => "thread",
        "required_tier" => 2,
        "payload" => %{"title" => "Handoff"}
      })

    assert {:error, {:posting_requires_attributes, _, _}} =
             StagedDrafts.publish_for_account(conn(:post, "/"), ctx.account, draft.handoff_id)

    assert HostedContentStore.get("thread", "draft_" <> draft.handoff_id) == nil

    {:ok, _} =
      HostedQualifications.grant(ctx.account.did, "passport_nfc", 2,
        verified_attributes: ["twn_citizen"]
      )

    assert {:ok, receipt} =
             StagedDrafts.publish_for_account(conn(:post, "/"), ctx.account, draft.handoff_id)

    assert receipt.publication_id

    assert {:error, :draft_already_published} =
             StagedDrafts.publish_for_account(conn(:post, "/"), ctx.account, draft.handoff_id)

    {:ok, saved} = StagedDrafts.get_for_account(ctx.account, draft.handoff_id)
    assert saved.payload == %{}
    assert {:error, :draft_already_published} = StagedDrafts.cancel(ctx.account, draft.handoff_id)
    assert Repo.aggregate(Op, :count) == 0
    assert Repo.aggregate(ReadFeedItem, :count) == 0
  end

  test "V3 cookie and bearer see current board rules but cannot authorize v1 deliberations",
       ctx do
    b = board(ctx.account, ["twn_citizen"])
    base = "/api/v1/forum-host/boards/#{b.hosted_board_id}/deliberations"
    assert request(:get, base, %{}).status == 200

    for payload <- [%{"mode" => "consensus_v1"}, %{"deliberation" => %{"mode" => "consensus_v1"}}] do
      assert request(:post, base, payload).status == 422
    end

    assert request(:put, base <> "/i/statements/s/vote", %{"stance" => "pass", "box" => %{}}).status ==
             422

    {:ok, web} = HostedCustody.create_session(ctx.other, "web", "test")

    for {expected, header} <- [
          {ctx.other.did, {"cookie", "elix_session=#{web.token}"}},
          {ctx.account.did, {"authorization", "Bearer #{ctx.token}"}}
        ] do
      call = fn method, path, payload ->
        {name, value} = header

        conn(method, path, Jason.encode!(payload))
        |> put_req_header("content-type", "application/json")
        |> put_req_header(name, value)
        |> Router.call(@opts)
      end

      assert %{"did" => did, "trust_tier" => 0} =
               body(call.(:get, "/api/v3/auth/me", %{}))["account"]

      assert did == expected

      thread = %{
        "entity_type" => "thread",
        "entity_id" => Ecto.UUID.generate(),
        "payload" => %{"boardId" => b.hosted_board_id, "title" => "Probe"}
      }

      assert call.(:post, "/api/v3/content", thread).status == 403

      {:ok, _} =
        HostedQualifications.grant(did, "passport_nfc", 2, verified_attributes: ["twn_citizen"])

      assert body(call.(:get, "/api/v3/auth/me", %{}))["account"]["trust_tier"] == 2
      assert call.(:post, "/api/v3/content", thread).status == 201
      item = base <> "/" <> Ecto.UUID.generate()
      vote = item <> "/statements/" <> Ecto.UUID.generate() <> "/vote"

      for {method, path} <- [post: base, put: vote, post: item <> "/responses/mine", delete: vote] do
        assert call.(method, path, %{}).status == 401
      end

      {:ok, _} = HostedQualifications.invalidate(did, "passport_nfc", "revoked", "twn_citizen")

      assert call.(:post, "/api/v3/content", Map.put(thread, "entity_id", Ecto.UUID.generate())).status ==
               403

      assert call.(:delete, vote, %{}).status == 401
      {:ok, _} = HostedQualifications.invalidate(did, "passport_nfc", "revoked")
    end
  end
end
