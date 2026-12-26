defmodule AnsibleRelay.FeedEngagementTest do
  use ExUnit.Case, async: false
  use Plug.Test
  import Ecto.Query
  alias AnsibleRelay.{Repo, HostedCustody, HostedContentStore}
  alias AnsibleRelay.Db.{HostedContent, ForumHostModerationAction}
  alias AnsibleRelay.ReadModel.Queries
  alias AnsibleRelay.Web.Router

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    AnsibleRelay.AbuseDetector.reset()
    %{owner: account(), viewer: account(), other: account()}
  end

  defp account do
    id = System.unique_integer([:positive])

    {:ok, a} =
      HostedCustody.register(%{
        handle: "engage_#{id}",
        auth_method: "email",
        auth_subject: "engage-#{id}@example.test"
      })

    a
  end

  defp write(a, type, id, payload, action \\ "insert") do
    HostedContentStore.write(nil, a, %{
      "entity_type" => type,
      "entity_id" => id,
      "payload" => payload,
      "action" => action
    })
  end

  defp reaction(a, id, type, target, kind \\ "happy") do
    write(a, "reaction", id, %{"targetType" => type, "targetId" => target, "reactionType" => kind})
  end

  defp item(id, viewer \\ nil) do
    Queries.explore(viewer_did: viewer).items |> Enum.find(&(&1.entity_id == id))
  end

  test "counts replies and reactions per exact target and returns only the viewer revision", c do
    {:ok, _} = write(c.owner, "note", "root", %{"content" => "Body"})
    {:ok, _} = write(c.owner, "post", "reply", %{"threadId" => "root", "content" => "Reply"})
    {:ok, mine} = reaction(c.viewer, "mine", "note", "root")
    {:ok, _} = reaction(c.other, "other", "note", "root", "sad")
    {:ok, _} = reaction(c.other, "on-reply", "post", "reply")
    row = item("root", c.viewer.did)
    assert row.comment_count == 1
    assert row.reaction_count == 2
    assert row.reaction_counts == %{"happy" => 1, "sad" => 1}
    assert row.my_reaction.id == "mine"
    assert row.my_reaction.revision == mine.publication_id
    refute Map.has_key?(row, :reactions)
    assert item("root").my_reaction == nil
    assert item("reply") == nil
    reply = Enum.find(Queries.thread_feed("root").items, &(&1.entity_id == "reply"))
    assert reply.reaction_count == 1
    assert reply.comment_count == 0
    assert {:error, :active_reaction_exists} = reaction(c.viewer, "duplicate", "note", "root")

    assert {:error, :not_original_author} =
             write(c.other, "reaction", "mine", %{"reactionType" => "angry"}, "update")
  end

  test "switch remove and reselect update current counts without reordering feed", c do
    {:ok, _} = write(c.owner, "murmur", "idea", %{"content" => "Idea"})
    {:ok, _} = write(c.owner, "note", "newer", %{"content" => "Newer"})
    before_ids = Enum.map(Queries.explore().items, & &1.entity_id)
    {:ok, session} = HostedCustody.create_session(c.viewer, "ios", "test")

    request = fn method, path, body ->
      conn(method, path, Jason.encode!(body))
      |> put_req_header("content-type", "application/json")
      |> put_req_header("authorization", "Bearer " <> session.token)
      |> Router.call(Router.init([]))
    end

    created =
      request.(:post, "/api/v3/content", %{
        "entity_type" => "reaction",
        "entity_id" => "choice",
        "payload" => %{"targetType" => "murmur", "targetId" => "idea", "reactionType" => "happy"}
      })

    assert created.status == 201
    assert item("idea", c.viewer.did).my_reaction.reactionType == "happy"

    assert request.(:patch, "/api/v3/content/reaction/choice", %{
             "payload" => %{"reactionType" => "angry"}
           }).status == 200

    assert item("idea").reaction_count == 1
    assert item("idea", c.viewer.did).my_reaction.reactionType == "angry"
    assert request.(:delete, "/api/v3/content/reaction/choice", %{}).status == 200
    assert item("idea").reaction_count == 0
    {:ok, _} = reaction(c.viewer, "new-choice", "murmur", "idea", "thumbsUp")
    assert item("idea").reaction_count == 1
    assert Enum.map(Queries.explore().items, & &1.entity_id) == before_ids
  end

  test "counts exclude private unlisted deleted unsigned and removed rows", c do
    {:ok, _} = write(c.owner, "note", "root", %{"content" => "Body"})

    for id <- ["public", "private", "unlisted", "deleted", "unsigned", "removed"] do
      {:ok, _} = write(c.owner, "post", id, %{"threadId" => "root", "content" => id})
    end

    for visibility <- ["private", "unlisted"] do
      Repo.update_all(from(x in HostedContent, where: x.entity_id == ^visibility),
        set: [visibility: visibility]
      )
    end

    Repo.update_all(from(x in HostedContent, where: x.entity_id == "unsigned"),
      set: [sig_verified: false]
    )

    {:ok, _} = write(c.owner, "post", "deleted", %{}, "delete")

    Repo.insert!(%ForumHostModerationAction{
      action: "remove_post_from_board",
      target_ref: "removed",
      board_id: "test",
      moderator_did: c.owner.did,
      reason_code: "spam"
    })

    assert item("root").comment_count == 1
  end

  test "read endpoint accepts a public viewer hint and empty targets have real zeroes", c do
    {:ok, _} = write(c.owner, "note", "zero", %{"content" => "Body"})
    {:ok, _} = reaction(c.viewer, "mine", "note", "zero")

    response =
      conn(:get, "/api/v1/explore?viewer=#{c.viewer.did}") |> Router.call(Router.init([]))

    assert response.status == 200
    row = Jason.decode!(response.resp_body)["items"] |> Enum.find(&(&1["entity_id"] == "zero"))
    assert row["my_reaction"]["id"] == "mine"
    assert row["comment_count"] == 0
    assert row["reaction_count"] == 1
    {:ok, _} = write(c.owner, "note", "zero", %{}, "delete")
    assert {:error, :invalid_reaction_target} = reaction(c.other, "no", "note", "zero")
  end

  test "light page preserves order/cursors and batch hydrates the exact same statistics", c do
    {:ok, _} = write(c.owner, "note", "root", %{"content" => "Body"})
    {:ok, _} = write(c.owner, "post", "reply", %{"threadId" => "root", "content" => "Reply"})
    {:ok, _} = reaction(c.viewer, "mine", "note", "root")
    inline = Queries.explore(viewer_did: c.viewer.did, limit: 1)
    light = Queries.explore(include_engagement: false, limit: 1)
    assert light.next_cursor == inline.next_cursor
    assert light.has_more == inline.has_more
    assert Enum.map(light.items, & &1.entity_id) == Enum.map(inline.items, & &1.entity_id)

    assert Enum.all?(
             light.items,
             &(not Map.has_key?(&1, :reaction_count) and &1.engagement_loaded == false)
           )

    targets =
      Enum.map(inline.items, &%{"entity_type" => &1.entity_type, "entity_id" => &1.entity_id})

    response =
      conn(:post, "/api/v1/engagement", Jason.encode!(%{targets: targets, viewer: c.viewer.did}))
      |> put_req_header("content-type", "application/json")
      |> Router.call(Router.init([]))

    assert response.status == 200
    assert get_resp_header(response, "cache-control") == ["private, no-store"]
    assert [timing] = get_resp_header(response, "server-timing")
    assert String.starts_with?(timing, "read;dur=")

    assert Jason.decode!(response.resp_body)["items"] ==
             Enum.map(
               inline.items,
               &(Map.take(&1, [
                   :entity_type,
                   :entity_id,
                   :reaction_count,
                   :reaction_counts,
                   :comment_count,
                   :my_reaction,
                   :engagement_loaded
                 ])
                 |> Jason.encode!()
                 |> Jason.decode!())
             )

    replies = Queries.thread_feed("root", include_engagement: false, content_only: true)
    refute Enum.any?(replies.items, &(&1.entity_type == "reaction"))
  end

  test "batch rejects oversized/malformed requests and hides deleted/private/removed targets",
       c do
    request = fn body ->
      conn(:post, "/api/v1/engagement", Jason.encode!(body))
      |> put_req_header("content-type", "application/json")
      |> Router.call(Router.init([]))
    end

    target = %{"entity_type" => "note", "entity_id" => "root"}

    for body <- [
          %{},
          %{targets: []},
          %{targets: List.duplicate(target, 101)},
          %{targets: [%{"entity_type" => "profile", "entity_id" => "x"}]},
          %{targets: [nil]}
        ] do
      assert request.(body).status == 422
    end

    {:ok, _} = write(c.owner, "note", "root", %{"content" => "Body"})
    assert length(Jason.decode!(request.(%{targets: [target, target]}).resp_body)["items"]) == 1

    Repo.update_all(from(x in HostedContent, where: x.entity_id == "root"),
      set: [visibility: "private"]
    )

    assert Jason.decode!(request.(%{targets: [target]}).resp_body)["items"] == []

    Repo.update_all(from(x in HostedContent, where: x.entity_id == "root"),
      set: [visibility: "public"]
    )

    Repo.insert!(%ForumHostModerationAction{
      action: "remove_post_from_board",
      target_ref: "root",
      board_id: "test",
      moderator_did: c.owner.did,
      reason_code: "spam"
    })

    assert Jason.decode!(request.(%{targets: [target]}).resp_body)["items"] == []
    {:ok, _} = write(c.owner, "note", "root", %{}, "delete")
    assert Jason.decode!(request.(%{targets: [target]}).resp_body)["items"] == []
  end

  test "light read never queries interaction children", c do
    {:ok, _} = write(c.owner, "note", "root", %{"content" => "Body"})
    parent = self()
    handler = "light-query-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:ansible_relay, :repo, :query],
      fn _, _, meta, _ -> send(parent, {:sql, meta.query}) end,
      nil
    )

    try do
      assert Queries.explore(include_engagement: false).items != []
      queries = collect_queries([])
      refute Enum.any?(queries, &String.contains?(&1, "reactionType"))
    after
      :telemetry.detach(handler)
    end
  end

  test "native aggregate queries return summaries instead of reply bodies", c do
    {:ok, _} = write(c.owner, "note", "popular", %{"content" => "Root"})

    for n <- 1..24 do
      {:ok, _} =
        write(c.owner, "post", "bulk-#{n}", %{
          "threadId" => "popular",
          "content" => String.duplicate("body", 1000)
        })
    end

    owner = self()
    handler = "aggregate-size-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:ansible_relay, :repo, :query],
      fn _, _, meta, _ ->
        case meta.result do
          {:ok, %{num_rows: n}} -> send(owner, {:rows, n})
          _ -> :ok
        end
      end,
      nil
    )

    try do
      assert %{items: [row]} =
               Queries.engagement([%{"entity_type" => "note", "entity_id" => "popular"}])

      assert row.comment_count == 24
      refute Map.has_key?(row, :payload)
      assert collect_row_counts([]) |> Enum.max() <= 1
    after
      :telemetry.detach(handler)
    end
  end

  defp collect_row_counts(acc) do
    receive do
      {:rows, count} -> collect_row_counts([count | acc])
    after
      0 -> acc
    end
  end

  defp collect_queries(acc) do
    receive do
      {:sql, query} -> collect_queries([query | acc])
    after
      0 -> acc
    end
  end

  test "unknown boards never contribute replies, viewer reactions or targets", c do
    {:ok, _} = write(c.owner, "note", "root", %{"content" => "Body"})
    {:ok, _} = write(c.owner, "post", "hidden", %{"threadId" => "root", "content" => "Reply"})
    {:ok, _} = reaction(c.viewer, "mine", "note", "root")

    Repo.update_all(from(x in HostedContent, where: x.entity_id in ["hidden", "mine"]),
      set: [board_id: "unknown"]
    )

    targets = [
      %{"entity_type" => "note", "entity_id" => "root"},
      %{"entity_type" => "post", "entity_id" => "hidden"}
    ]

    assert [%{entity_id: "root", comment_count: 0, reaction_count: 0, my_reaction: nil}] =
             Queries.engagement(targets, viewer_did: c.viewer.did).items
  end
end
