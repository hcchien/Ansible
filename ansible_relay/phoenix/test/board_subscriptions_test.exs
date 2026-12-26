defmodule AnsibleRelay.BoardSubscriptionsTest do
  use ExUnit.Case, async: false
  use Plug.Test
  import Ecto.Query
  alias AnsibleRelay.{Repo, HostedCustody, HostedContentStore, BoardSubscriptions}
  alias AnsibleRelay.Db.{ForumHostBoard, ReadFollowEdge, HostedContent}
  alias AnsibleRelay.ForumHost.Store
  alias AnsibleRelay.Web.Router

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    {a, token} = account()
    {b, other_token} = account()

    {:ok, board} =
      Store.create_board(%{
        intent_id: Ecto.UUID.generate(),
        author_did: a.did,
        title: "Subscriptions #{System.unique_integer([:positive])}",
        description: "",
        tags: [],
        posting_policy: %{"min_post_tier" => 2}
      })

    %{account: a, token: token, other: b, other_token: other_token, board: board}
  end

  defp account do
    id = System.unique_integer([:positive])

    {:ok, a} =
      HostedCustody.register(%{
        handle: "subs_#{id}",
        auth_method: "email",
        auth_subject: "subs-#{id}@example.test"
      })

    {:ok, s} = HostedCustody.create_session(a, "ios", "test")
    {a, s.token}
  end

  defp request(method, path, token, body \\ %{}) do
    c =
      conn(method, path, Jason.encode!(body))
      |> put_req_header("content-type", "application/json")

    c = if token, do: put_req_header(c, "authorization", "Bearer " <> token), else: c
    Router.call(c, Router.init([]))
  end

  defp body(c), do: Jason.decode!(c.resp_body)

  defp set(c, value, id \\ nil),
    do:
      request(:post, "/api/v3/board-subscriptions", c.token, %{
        board_id: id || c.board.hosted_board_id,
        subscribed: value,
        account_id: c.other.id
      })

  test "owner-only, idempotent, aliases canonicalized and no posting qualification required", c do
    assert c.account.trust_tier == 0
    assert set(c, true, c.board.slug).status == 200
    assert set(c, true, to_string(c.board.board_id)).status == 200
    response = request(:get, "/api/v3/board-subscriptions?reader=#{c.other.did}", c.token)
    assert body(response)["board_ids"] == [c.board.hosted_board_id]
    assert get_resp_header(response, "cache-control") == ["private, no-store"]

    assert body(
             request(:get, "/api/v3/board-subscriptions?reader=#{c.account.did}", c.other_token)
           )["board_ids"] == []

    assert Repo.aggregate("hosted_board_subscriptions", :count) == 1
    assert set(c, false).status == 200
    assert set(c, false).status == 200
    assert BoardSubscriptions.list(c.account.id) == []
  end

  test "anonymous and expired sessions cannot access preferences or private home", c do
    for path <- ["/api/v3/board-subscriptions", "/api/v3/home?reader=#{c.account.did}"] do
      assert request(:get, path, nil).status == 401
      assert request(:get, path, "invalid").status == 401
    end

    assert request(:post, "/api/v3/board-subscriptions", nil, %{
             board_id: c.board.hosted_board_id,
             subscribed: true
           }).status == 401
  end

  test "cookie writes require allowed origin; invalid booleans and nonpublic boards rejected",
       c do
    old = Application.get_env(:ansible_relay, :web_allowed_origins)
    Application.put_env(:ansible_relay, :web_allowed_origins, ["https://elix.cool"])

    on_exit(fn ->
      if old,
        do: Application.put_env(:ansible_relay, :web_allowed_origins, old),
        else: Application.delete_env(:ansible_relay, :web_allowed_origins)
    end)

    for {origin, status} <- [
          {nil, 403},
          {"https://evil.example", 403},
          {"https://elix.cool", 200}
        ] do
      conn =
        conn(
          :post,
          "/api/v3/board-subscriptions",
          Jason.encode!(%{board_id: c.board.hosted_board_id, subscribed: true})
        )
        |> put_req_header("content-type", "application/json")
        |> put_req_header("cookie", "elix_session=#{c.token}")

      conn = if origin, do: put_req_header(conn, "origin", origin), else: conn
      assert Router.call(conn, Router.init([])).status == status
    end

    assert set(c, "true").status == 422
    assert set(c, true, "missing-board").status == 404

    Repo.update_all(
      from(b in ForumHostBoard, where: b.hosted_board_id == ^c.board.hosted_board_id),
      set: [content_visibility: "host_visible"]
    )

    assert set(c, true).status == 404
    assert BoardSubscriptions.list(c.account.id) == []
    assert set(c, false).status == 200
    assert Repo.aggregate("hosted_board_subscriptions", :count) == 0
  end

  test "guest home excludes personal posts before pagination and private home never falls back",
       c do
    for id <- ["first", "second", "personal"] do
      {:ok, _} =
        HostedContentStore.write(nil, c.other, %{
          "entity_type" => "note",
          "entity_id" => id,
          "action" => "insert",
          "payload" => %{"content" => id}
        })

      if id != "personal" do
        Repo.update_all(from(f in HostedContent, where: f.entity_id == ^id),
          set: [entity_type: "thread", board_id: c.board.hosted_board_id]
        )
      end
    end

    assert %{"items" => [], "has_more" => false, "next_cursor" => nil} =
             body(request(:get, "/api/v3/home", c.token))

    assert Enum.any?(
             body(request(:get, "/api/v1/explore", nil))["items"],
             &(&1["entity_id"] == "personal")
           )

    assert set(c, true).status == 200
    assert length(body(request(:get, "/api/v3/home", c.token))["items"]) == 2
    assert set(c, false).status == 200
    assert body(request(:get, "/api/v3/home", c.token))["items"] == []

    for sort <- ["chronological", "human_weighted"] do
      url = "/api/v1/explore?scope=boards&sort=#{sort}&limit=1&include_engagement=false"
      page = body(request(:get, url, nil))
      assert [%{"entity_id" => "second"}] = page["items"]
      assert page["has_more"]
      next = body(request(:get, url <> "&cursor=#{page["next_cursor"]}", nil))
      assert [%{"entity_id" => "first"}] = next["items"]
      refute next["has_more"]
    end
  end

  test "private home unions followed authors and board roots without duplicates; public reader reveals no subscriptions",
       c do
    {unfollowed, _} = account()

    Repo.insert!(%ReadFollowEdge{
      follower_did: c.account.did,
      author_did: c.other.did,
      created_at: DateTime.utc_now()
    })

    for {id, author, board} <- [
          {"followed", c.other, nil},
          {"both", c.other, c.board.hosted_board_id},
          {"subscribed", unfollowed, to_string(c.board.board_id)},
          {"unrelated", unfollowed, nil}
        ] do
      {:ok, _} =
        HostedContentStore.write(nil, author, %{
          "entity_type" => "note",
          "entity_id" => id,
          "action" => "insert",
          "payload" => %{"content" => id}
        })

      if board,
        do:
          Repo.update_all(from(f in HostedContent, where: f.entity_id == ^id),
            set: [board_id: board]
          )
    end

    assert set(c, true).status == 200

    response =
      request(:get, "/api/v3/home?include_engagement=false&reader=#{unfollowed.did}", c.token)

    rows = body(response)["items"]
    assert Enum.sort(Enum.map(rows, & &1["entity_id"])) == ~w(both followed subscribed)
    assert Enum.all?(rows, &(&1["engagement_loaded"] == false))
    public = request(:get, "/api/v1/home?reader=#{c.account.did}", nil) |> body()
    assert Enum.sort(Enum.map(public["items"], & &1["entity_id"])) == ~w(both followed)
    page = request(:get, "/api/v3/home?limit=1", c.token) |> body()
    assert page["has_more"]
    next = request(:get, "/api/v3/home?limit=2&cursor=#{page["next_cursor"]}", c.token) |> body()
    assert length(next["items"]) == 2
    assert Enum.uniq_by(page["items"] ++ next["items"], & &1["entity_id"]) |> length() == 3
    assert set(c, false).status == 200

    assert request(:get, "/api/v3/home", c.token) |> body() |> Map.fetch!("items") |> length() ==
             2
  end

  test "private authors are session-bound, reversible and never projected as follows", c do
    path = "/api/v3/private-authors"
    args = %{expected_author_did: c.account.did, author_did: c.other.did}
    assert request(:post, path, nil, args).status == 401
    assert request(:post, path, c.other_token, args).status == 409
    assert request(:post, path, c.token, %{args | author_did: c.account.did}).status == 422
    assert request(:post, path, c.token, Map.put(args, :subscribed, nil)).status == 422

    assert request(:post, path, c.token, %{
             author_did: "did:test:missing",
             expected_author_did: c.account.did,
             subscribed: true
           }).status == 404

    {:ok, _} =
      HostedContentStore.write(nil, c.other, %{
        "entity_type" => "note",
        "entity_id" => "personal",
        "payload" => %{"content" => "example"}
      })

    assert set(c, true).status == 200
    assert body(request(:get, "/api/v3/home", c.token))["items"] == []

    for _ <- 1..2 do
      assert body(request(:post, path, c.token, Map.put(args, :subscribed, true)))["subscribed"]
    end

    assert body(request(:post, path, c.token, args))["subscribed"]
    assert AnsibleRelay.PrivateAuthors.list(c.other.id) == []
    assert Repo.aggregate(ReadFollowEdge, :count) == 0
    assert Repo.aggregate(HostedContent, :count) == 1
    assert [%{"entity_id" => "personal"}] = body(request(:get, "/api/v3/home", c.token))["items"]
    assert body(request(:get, "/api/v3/home?min_trust_tier=2", c.token))["items"] == []

    assert body(request(:post, path, c.token, Map.put(args, :subscribed, false)))["subscribed"] ==
             false

    assert body(request(:get, "/api/v3/home", c.token))["items"] == []
  end

  test "a public byline can represent a legacy DID but unlisted content cannot", c do
    did = "did:elix:legacy"

    {:ok, _} =
      HostedContentStore.write(nil, c.other, %{
        "entity_type" => "note",
        "entity_id" => "byline",
        "payload" => %{"content" => "example"}
      })

    item = from(f in HostedContent, where: f.entity_id == "byline")
    Repo.update_all(item, set: [author_did: did])
    path = "/api/v1/profiles/" <> did

    assert %{"reason" => "public_byline", "did" => ^did, "trust_tier" => 0} =
             body(request(:get, path, nil))

    Repo.update_all(item, set: [visibility: "unlisted"])
    assert request(:get, path, nil).status == 404
  end

  test "federated scope remains valid only for follows", c do
    params = %{
      "entity_type" => "follow",
      "entity_id" => c.other.did,
      "payload" => %{"visibility" => "federated"}
    }

    assert {:ok, _} = HostedContentStore.write(nil, c.account, params)

    assert {:ok, %{deleted: true}} =
             HostedContentStore.write(nil, c.account, Map.put(params, "action", "delete"))

    assert {:error, :invalid_visibility} =
             HostedContentStore.write(nil, c.account, Map.put(params, "entity_type", "note"))
  end

  test "home and engagement stay read-only within five statements including board policies", c do
    assert set(c, true).status == 200

    Repo.insert!(%ReadFollowEdge{
      follower_did: c.account.did,
      author_did: c.other.did,
      created_at: DateTime.utc_now()
    })

    for i <- 1..10 do
      {:ok, _} =
        HostedContentStore.write(nil, c.other, %{
          "entity_type" => "note",
          "entity_id" => "cost-#{i}",
          "payload" => %{"content" => "Body"}
        })
    end

    Repo.update_all(from(f in HostedContent, where: f.entity_id == "cost-1"),
      set: [entity_type: "thread", board_id: to_string(c.board.board_id)]
    )

    for action <- ["lock_thread", "unlock_thread", "lock_thread"] do
      Repo.insert!(%AnsibleRelay.Db.ForumHostModerationAction{
        action: action,
        target_ref: "cost-1",
        moderator_did: c.other.did,
        board_id: c.board.hosted_board_id,
        reason_code: "test"
      })
    end

    ref = make_ref()

    :ok =
      :telemetry.attach(
        ref,
        [:ansible_relay, :repo, :query],
        fn _, _, m, pid ->
          if self() == pid,
            do: send(pid, {:feed_statement, m.result |> elem(1) |> Map.get(:command)})
        end,
        self()
      )

    on_exit(fn -> :telemetry.detach(ref) end)

    for _ <- 1..2 do
      rows =
        request(:get, "/api/v3/home?limit=10&include_engagement=false", c.token)
        |> body()
        |> Map.fetch!("items")

      assert length(rows) == 10
      assert List.last(rows)["locked"]
      targets = Enum.map(rows, &Map.take(&1, ["entity_type", "entity_id"]))

      stats =
        request(:post, "/api/v1/engagement", nil, %{targets: targets, viewer: c.account.did})
        |> body()

      assert length(stats["items"]) == 10
      for _ <- 1..5, do: assert_received({:feed_statement, :select})
      refute_received {:feed_statement, _}
    end

    Repo.update_all(from(f in HostedContent, where: f.entity_id in ["cost-1", "cost-2"]),
      set: [trust_tier: 2]
    )

    url = "/api/v3/home?sort=human_weighted&min_trust_tier=2&limit=1"
    first = request(:get, url, c.token) |> body()
    assert [%{"entity_id" => "cost-2"}] = first["items"]
    next = request(:get, url <> "&cursor=#{first["next_cursor"]}", c.token) |> body()
    assert [%{"entity_id" => "cost-1"}] = next["items"]
    refute next["has_more"]

    {:ok, _} = HostedCustody.revoke_session(c.token)
    assert request(:get, "/api/v3/home", c.token).status == 401
  end
end
