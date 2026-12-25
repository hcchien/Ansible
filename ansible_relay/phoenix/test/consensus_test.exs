defmodule AnsibleRelay.ConsensusTest do
  use ExUnit.Case, async: false
  import Plug.Test
  import Plug.Conn
  alias AnsibleRelay.{Repo, HostedCustody, HostedQualifications, Consensus}
  alias AnsibleRelay.Consensus.Clock
  alias AnsibleRelay.Web.Router
  alias AnsibleRelay.ForumHost.Store
  defp uuid, do: Ecto.UUID.generate()

  defp account do
    id = System.unique_integer([:positive])

    {:ok, a} =
      HostedCustody.register(%{
        handle: "p1_#{id}",
        auth_method: "email",
        auth_subject: "p1-#{id}@example.test"
      })

    {:ok, s} = HostedCustody.create_session(a, "ios", "test")
    {a, s.token}
  end

  defp board(a) do
    {:ok, b} =
      Store.create_board(%{
        intent_id: uuid(),
        author_did: a.did,
        title: "P1 #{uuid()}",
        description: "",
        tags: [],
        posting_policy: %{"min_post_tier" => 0}
      })

    b
  end

  defp request(method, path, token, p \\ %{}, status \\ 200) do
    c = conn(method, path, Jason.encode!(p)) |> put_req_header("content-type", "application/json")
    c = if token, do: put_req_header(c, "authorization", "Bearer " <> token), else: c
    r = Router.call(c, Router.init([]))

    assert r.status == status,
           "#{method} #{path} expected #{status}, got #{r.status}"

    Jason.decode!(r.resp_body)
  end

  defp draft do
    %{
      mode: "consensus_v1",
      intent_id: uuid(),
      title: "Working together",
      prompt: "Remote?",
      context: "",
      source_urls: [],
      export_mode: "aggregates_only",
      closes_at: DateTime.add(DateTime.utc_now(), 3600),
      anchor_text: "Remote",
      seed_statements: ["a", "b", "c"]
    }
  end

  setup_all do
    folder = Path.join(System.tmp_dir!(), "p1-" <> uuid())
    File.mkdir_p!(folder)
    File.chmod!(folder, 0o700)
    socket = Path.join("/tmp", uuid() <> ".sock")
    prev = System.get_env("CONSENSUS_SOCKET")
    System.put_env("CONSENSUS_SOCKET", socket)

    port =
      Port.open({:spawn_executable, System.find_executable("env")}, [
        :binary,
        :exit_status,
        args: [
          "-i",
          "CONSENSUS_KEYS=#{folder}",
          "CONSENSUS_SOCKET=#{socket}",
          System.find_executable("node"),
          "../../tools/consensus_p1/service.mjs",
          "--test-parent"
        ]
      ])

    on_exit(fn ->
      if Port.info(port), do: Port.close(port)

      if prev,
        do: System.put_env("CONSENSUS_SOCKET", prev),
        else: System.delete_env("CONSENSUS_SOCKET")

      File.rm(socket)
      File.rm_rf!(folder)
    end)

    Enum.reduce_while(1..100, nil, fn _, _ ->
      if File.exists?(socket), do: {:halt, :ok}, else: {:cont, Process.sleep(20)}
    end)

    assert File.exists?(socket)
    %{key_dir: folder}
  end

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo, ownership_timeout: 600_000)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    {a, token} = account()
    b = board(a)
    other = board(a)

    vars = %{
      "TASTE_BOARDS" => b.hosted_board_id <> "," <> other.hosted_board_id,
      "CONSENSUS_BOARDS" => b.hosted_board_id <> "," <> other.hosted_board_id,
      "CONSENSUS_INDEX_KEY" => Base.encode16(:crypto.strong_rand_bytes(32))
    }

    previous = Map.new(vars, fn {k, _} -> {k, System.get_env(k)} end)
    System.put_env(vars)

    on_exit(fn ->
      for {k, v} <- previous, do: if(v, do: System.put_env(k, v), else: System.delete_env(k))
    end)

    base = "/api/v3/boards/#{b.hosted_board_id}/deliberations"
    %{a: a, b: b, other: other, base: base, token: token}
  end

  test "home highlights only rank active public topics by recent distinct visible reply authors",
       c do
    path = "/api/v3/deliberations/highlights"
    assert request(:get, path, nil)["enabled"] == false
    System.put_env("PUBLIC_DELIBERATIONS", "1")
    on_exit(fn -> System.delete_env("PUBLIC_DELIBERATIONS") end)
    now = System.system_time(:second)
    reply = fn who -> %{statement_id: "s", author: who, created: now} end

    for n <- 1..8 do
      replies =
        case n do
          1 -> [reply.("a"), reply.("b")]
          2 -> List.duplicate(reply.("a"), 4)
          3 -> [%{reply.("c") | created: now - 604_801}]
          4 -> [%{reply.("d") | statement_id: "removed"}]
          _ -> []
        end

      state = %{
        title: "T#{n}",
        prompt: "問題#{n}",
        closes_at: "2030-01-01T00:00:00Z",
        created: now - 10 + n,
        end: if(n == 7, do: now, else: now + 600),
        status: "collecting",
        replies: replies,
        items: [%{id: "s"}, %{id: "removed", removed: true}]
      }

      scope = if n == 8, do: c.b.hosted_board_id, else: "elix:public"

      Repo.query!("INSERT INTO consensus_topics(id,board,creation,state) VALUES ($1,$2,$3,$4)", [
        uuid(),
        scope,
        uuid(),
        state
      ])
    end

    data = request(:get, path, nil)
    assert [%{"prompt" => "問題6", "closes_at" => "2030-01-01T00:00:00Z"} | _] = data["latest"]
    assert Enum.map(data["latest"], & &1["title"]) == ~w(T6 T5 T4 T3 T2)
    assert Enum.map(data["hot"], & &1["title"]) == ~w(T1 T2 T6 T5 T4)
    assert Enum.all?(data["hot"], &(Enum.sort(Map.keys(&1)) == ~w(id title)))
  end

  describe "private editorial queue" do
    setup c do
      previous = System.get_env("CONSENSUS_EDITORIAL_BOARD")
      System.put_env("CONSENSUS_EDITORIAL_BOARD", c.b.hosted_board_id)

      on_exit(fn ->
        if previous,
          do: System.put_env("CONSENSUS_EDITORIAL_BOARD", previous),
          else: System.delete_env("CONSENSUS_EDITORIAL_BOARD")

        Application.delete_env(:ansible_relay, :editorial_articles)
      end)

      Repo.query!("CREATE SCHEMA IF NOT EXISTS editorial")

      Repo.query!(
        "CREATE TABLE IF NOT EXISTS editorial.drafts (event_id uuid primary key,revision bigint,body jsonb,state text,expires_at timestamptz,created_at timestamptz default now())"
      )

      id = uuid()

      articles =
        for k <- ~w(A B C D),
            do: %{
              "id" => uuid(),
              "source_id" => k,
              "canonical_url" => "https://example.org/" <> k,
              "title" => "新聞" <> k,
              "revision" => 1,
              "publisher_group" => k
            }

      evidence =
        Map.new(articles, fn s ->
          {s["source_id"],
           %{
             "id" => s["id"],
             "source_id" => s["source_id"],
             "revision" => 1,
             "url" => s["canonical_url"],
             "group" => s["publisher_group"],
             "text" => s["title"]
           }}
        end)

      Application.put_env(:ansible_relay, :editorial_articles, fn _ -> {:ok, articles} end)

      fields = %{
        "title" => "試辦夜間公車",
        "prompt" => "如何規劃？",
        "context" => "議會討論中",
        "anchor_text" => "市府應試辦",
        "seed_statements" => ["先試辦兩條路線", "保留日間票價", "應公布運量"]
      }

      body =
        Map.merge(fields, %{
          "event" => id,
          "revision" => 1,
          "ai_assisted" => true,
          "publisher_count" => 4,
          "evidence" => evidence,
          "evidence_refs" => ["A", "B"],
          "rationale" => "private test notes"
        })

      Repo.query!(
        "INSERT INTO editorial.drafts(event_id,revision,body,state,expires_at) VALUES ($1,1,$2,'needs_review',now()+interval '1 day')",
        [Ecto.UUID.dump!(id), body]
      )

      params = %{
        event: id,
        revision: 1,
        version: 0,
        fields: fields,
        consent: true,
        handle: c.a.handle,
        closes_at: DateTime.add(DateTime.utc_now(), 3600)
      }

      %{path: c.base <> "/editorial/", params: params}
    end

    test "independent public deliberations only accept designated hosts", c do
      {_, visitor} = account()
      System.put_env("PUBLIC_DELIBERATIONS", "1")
      System.put_env("PUBLIC_DELIBERATION_HOSTS", c.a.id)
      System.put_env("CONSENSUS_EDITORIAL_BOARD", "elix:public")
      System.put_env("CONSENSUS_BOARDS", "")

      {:ok, _} = HostedQualifications.grant(c.a.did, "passport_nfc", 2)

      on_exit(fn ->
        System.delete_env("PUBLIC_DELIBERATIONS")
        System.delete_env("PUBLIC_DELIBERATION_HOSTS")
      end)

      base = "/api/v3/public-deliberations"
      assert request(:get, base, nil) == []
      request(:post, base, visitor, draft(), 403)
      request(:post, base <> "/editorial/list", visitor, %{}, 403)
      request(:post, c.path <> "list", c.token, %{}, 404)
      assert length(request(:post, base <> "/editorial/list", c.token)["drafts"]) == 1

      assert request(:post, base <> "/editorial/open", c.token, c.params)["fields"]["title"] ==
               "試辦夜間公車"

      %{"topic" => topic} = request(:post, base <> "/editorial/publish", c.token, c.params)

      assert %{"boards" => [%{"standalone" => true, "topics" => [card]}]} =
               request(:get, "/api/v3/deliberations/featured", nil)
      assert card["id"] == topic
      assert Map.keys(card) |> Enum.sort() == ~w(created id prompt status title)
      request(:post, base <> "/" <> topic <> "/related-threads", c.token,
        %{board_id: c.b.hosted_board_id, thread_id: "unrelated"}, 404)

      assert request(:get, base <> "/" <> topic, nil)["canonical_url"] ==
               "https://elix.cool/deliberations/" <> topic
    end

    test "board restriction and private queue", c do
      {_, visitor} = account()
      request(:post, c.path <> "list", nil, %{}, 401)
      request(:post, c.path <> "open", visitor, c.params, 403)
      request(:post, c.path <> "publish", visitor, c.params, 403)

      request(
        :post,
        "/api/v3/boards/#{c.other.hosted_board_id}/deliberations/editorial/list",
        c.token,
        %{},
        404
      )

      assert [%{"title" => "試辦夜間公車"}] = request(:post, c.path <> "list", c.token)["drafts"]
      assert request(:get, c.base, nil) == []
      assert request(:post, c.path <> "open", c.token, c.params)["evidence"]["A"]["text"] == "新聞A"
    end

    test "focus follows cited articles through edits and publication", c do
      rows = [%{"ref" => "B", "focus" => "新聞乙"}, %{"ref" => "A", "focus" => "新聞甲"}]

      Repo.query!("UPDATE editorial.drafts SET body = body || $1::jsonb", [
        %{"source_focus" => rows}
      ])

      assert request(:post, c.path <> "open", c.token, c.params)["original"]["source_focus"] ==
               rows

      request(:post, c.path <> "publish", c.token, c.params, 422)
      [b, a] = rows

      for invalid <- [
            [a],
            [a, a],
            [a, %{b | "ref" => "C"}],
            [a, Map.put(b, "url", "https://other.org")],
            [a, %{b | "focus" => " "}],
            [a, %{b | "focus" => String.duplicate("字", 161)}]
          ] do
        request(
          :post,
          c.path <> "save",
          c.token,
          put_in(c.params, [:fields, "source_focus"], invalid),
          422
        )
      end

      updated = [b, %{a | "focus" => "主持人核定"}]
      params = put_in(c.params, [:fields, "source_focus"], updated)
      assert request(:post, c.path <> "save", c.token, params)["version"] == 1

      assert request(:post, c.path <> "open", c.token, params)["fields"]["source_focus"] ==
               updated

      request(:post, c.path <> "publish", c.token, %{params | version: 1})
      assert [topic] = request(:get, c.base, nil)

      assert topic["source_references"] == [
               %{"url" => "https://example.org/A", "title" => "新聞A", "viewpoint" => "主持人核定"},
               %{"url" => "https://example.org/B", "title" => "新聞B", "viewpoint" => "新聞乙"}
             ]

      refute Map.has_key?(topic, "source_focus")
    end

    test "save, preview, stale rejection, consent and atomic publish replay", c do
      p = put_in(c.params, [:fields, "title"], "延長公車時間")
      saved = request(:post, c.path <> "save", c.token, p)
      assert saved["version"] == 1
      assert request(:post, c.path <> "save", c.token, p) == saved
      assert request(:post, c.path <> "open", c.token, p)["fields"]["title"] == "延長公車時間"
      request(:post, c.path <> "publish", c.token, p, 409)
      p = %{p | version: 1}
      request(:post, c.path <> "publish", c.token, %{p | consent: false}, 403)

      request(
        :post,
        c.path <> "publish",
        c.token,
        %{p | closes_at: DateTime.add(DateTime.utc_now(), 91, :day)},
        422
      )

      assert request(:get, c.base, nil) == []
      result = request(:post, c.path <> "publish", c.token, p)
      assert result == request(:post, c.path <> "publish", c.token, p)
      assert request(:post, c.path <> "list", c.token)["drafts"] == []
      assert [t] = request(:get, c.base, nil)
      assert t["id"] == result["topic"] and t["ai_assisted"] and t["host"] == c.a.handle
      assert t["title"] == "延長公車時間"
      assert t["source_urls"] == ["https://example.org/A", "https://example.org/B"]
      assert length(t["statements"]) == 4
      refute Jason.encode!(t) =~ "private test notes"
      request(:post, c.path <> "reject", c.token, Map.put(p, :reason, "too late"), 409)
    end

    test "a second moderator cannot overwrite a newer revision or bypass owner-only creation",
         c do
      {second, token} = account()

      Repo.query!(
        "UPDATE forum_host_boards SET moderation_policy=$1, posting_policy=$2 WHERE hosted_board_id=$3",
        [
          %{"moderators" => [second.did]},
          %{"min_post_tier" => 0, "deliberation_creation" => "owners"},
          c.b.hosted_board_id
        ]
      )

      assert request(:post, c.path <> "open", token, c.params)["version"] == 0
      request(:post, c.path <> "save", c.token, c.params)
      request(:post, c.path <> "save", token, c.params, 409)

      request(
        :post,
        c.path <> "publish",
        token,
        %{c.params | version: 1, handle: second.handle},
        403
      )

      assert request(:get, c.base, nil) == []
    end

    test "failure recording the decision rolls back publication", c do
      Repo.query!(
        "ALTER TABLE consensus_draft_reviews ADD CONSTRAINT no_publish CHECK (decision <> 'publish')"
      )

      request(:post, c.path <> "publish", c.token, c.params, 503)
      assert request(:get, c.base, nil) == []
      assert length(request(:post, c.path <> "list", c.token)["drafts"]) == 1
    end

    test "rejection is terminal across event revisions and never public", c do
      p = Map.put(c.params, :reason, "來源不足")
      res = request(:post, c.path <> "reject", c.token, p)
      assert res == request(:post, c.path <> "reject", c.token, p)
      request(:post, c.path <> "open", c.token, c.params, 409)

      Repo.query!(
        "UPDATE editorial.drafts SET revision=2,body=jsonb_set(body,'{revision}','2') WHERE event_id=$1",
        [Ecto.UUID.dump!(p.event)]
      )

      next = %{c.params | revision: 2}

      for op <- ~w(open save reject publish) do
        request(:post, c.path <> op, c.token, next, 409)
      end

      request(:post, c.path <> "publish", c.token, c.params, 409)
      assert request(:post, c.path <> "list", c.token)["drafts"] == []
      assert request(:get, c.base, nil) == []
    end

    test "tampered, stale, unverifiable and expired evidence cannot be published", c do
      request(
        :post,
        c.path <> "publish",
        c.token,
        put_in(c.params, [:fields, "source_urls"], []),
        422
      )

      Application.put_env(:ansible_relay, :editorial_articles, fn _ -> {:ok, []} end)
      request(:post, c.path <> "publish", c.token, c.params, 409)
      Application.put_env(:ansible_relay, :editorial_articles, fn _ -> {:error, :unavailable} end)
      request(:post, c.path <> "publish", c.token, c.params, 503)
      Repo.query!("UPDATE editorial.drafts SET expires_at=now()")
      request(:post, c.path <> "publish", c.token, c.params, 409)
      assert request(:get, c.base, nil) == []
    end
  end

  test "public pilot directory separates allowlists and suppresses unknown boards", c do
    System.put_env("TASTE_BOARDS", c.b.hosted_board_id <> ",missing")
    System.put_env("CONSENSUS_BOARDS", c.other.hosted_board_id)
    %{"boards" => entries} = request(:get, "/api/v3/discussion-pilots", nil)
    assert length(entries) == 2

    assert Enum.any?(
             entries,
             &(&1["id"] == c.b.hosted_board_id and &1["taste"] and not &1["consensus"])
           )

    assert Enum.any?(
             entries,
             &(&1["id"] == c.other.hosted_board_id and &1["consensus"] and not &1["taste"])
           )

    System.delete_env("CONSENSUS_INDEX_KEY")
    System.delete_env("TASTE_BOARDS")
    assert %{"boards" => []} == request(:get, "/api/v3/discussion-pilots", nil)
  end

  test "activity needs two decisions, rejects replay, allows exits while paused", c do
    id = c.b.hosted_board_id
    post = "event-" <> uuid()
    path = "/api/v3/boards/#{id}/companions/#{post}"
    old = Map.new(~w(COMPANION_BOARDS COMPANION_PAUSED), &{&1, System.get_env(&1)})

    on_exit(fn ->
      for {k, v} <- old, do: if(v, do: System.put_env(k, v), else: System.delete_env(k))
    end)

    System.put_env("COMPANION_BOARDS", id)
    System.delete_env("COMPANION_PAUSED")

    request(
      :post,
      "/api/v3/content",
      c.token,
      %{
        entity_type: "thread",
        entity_id: post,
        payload: %{boardId: id, title: "Movie", content: "Discuss"}
      },
      201
    )

    {a, token} = account()
    get = fn -> request(:get, path, nil) end
    base = %{version: 0, revision: get.()["revision"], consent: true}

    invite =
      Map.merge(base, %{
        action: "invite",
        domain: "film",
        day: Date.to_iso8601(Date.add(Date.utc_today(), 2)),
        area: "北部",
        period: "晚上"
      })

    request(:post, path, token, invite, 403)
    request(:post, path, c.token, Map.put(invite, :phone, "private"), 422)
    request(:post, path, c.token, invite)
    join = Map.merge(base, %{version: 1, action: "join"})
    request(:post, path, c.token, join, 403)
    request(:post, path, token, join)
    request(:post, path, token, join, 409)
    refute get.()["event"]["members"][a.did]["confirmed"]
    confirm = Map.merge(base, %{version: 2, action: "confirm", target: a.did})
    request(:post, path, token, confirm, 403)
    request(:post, path, c.token, confirm)
    assert get.()["event"]["members"][a.did]["confirmed"]
    request(:post, path, token, Map.merge(base, %{version: 3, action: "report"}))
    System.put_env("COMPANION_PAUSED", "1")
    request(:post, path, token, Map.merge(base, %{version: 3, action: "leave"}))
    assert get.()["event"]["members"] == %{}
    request(:post, path, token, %{join | version: 4}, 403)
    request(:post, path, c.token, Map.merge(base, %{version: 4, action: "cancel"}))
    assert get.()["event"] == nil
    System.delete_env("COMPANION_PAUSED")
    request(:post, path, c.token, %{invite | version: 5})
    request(:post, path, token, %{join | version: 6})
    request(:post, path, c.token, %{confirm | version: 7, action: "remove"})
    refute Map.has_key?(get.(), "excluded")
    request(:post, path, token, %{join | version: 8}, 403)

    Repo.query!(
      "UPDATE companion_events SET state=jsonb_set(state,'{until}','0') WHERE post=$1",
      [post]
    )

    assert get.()["event"] == nil
    request(:post, path, token, %{join | version: 8}, 409)
  end

  test "independent domains override the legacy list and pause separately", c do
    keys = ~w(TASTE_FOOD_BOARDS TASTE_FILM_BOARDS TASTE_PAUSE_FOOD)
    old = Map.new(keys, &{&1, System.get_env(&1)})

    on_exit(fn ->
      for {k, v} <- old, do: if(v, do: System.put_env(k, v), else: System.delete_env(k))
    end)

    id = c.b.hosted_board_id
    System.put_env("TASTE_FOOD_BOARDS", id)
    System.put_env("TASTE_FILM_BOARDS", c.other.hosted_board_id)
    System.put_env("TASTE_PAUSE_FOOD", "1")

    assert Enum.find(request(:get, "/api/v3/discussion-pilots", nil)["boards"], &(&1["id"] == id))[
             "taste_domains"
           ] == ["food"]

    path = "/api/v3/boards/#{id}/taste/candidates?domain="
    request(:get, path <> "film", nil, %{}, 404)
    assert %{"paused" => true, "reviews" => []} = request(:get, path <> "food", nil)

    refute request(
             :get,
             "/api/v3/boards/#{c.other.hosted_board_id}/taste/candidates?domain=film",
             nil
           )["paused"]
  end

  test "taste signed reviews, closed schema, author rights, review and withdrawal", c do
    {a, token} = account()
    id = c.b.hosted_board_id
    base = "/api/v3/boards/#{id}/taste"
    post = "taste-" <> uuid()
    path = base <> "/reviews/" <> post

    request(
      :post,
      "/api/v3/content",
      token,
      %{
        entity_type: "thread",
        entity_id: post,
        payload: %{boardId: id, title: "A review", content: "First visit"}
      },
      201
    )

    assert request(:get, path, nil)["author"] == a.did

    request(
      :get,
      "/api/v3/boards/#{c.other.hosted_board_id}/taste/reviews/" <> post,
      nil,
      %{},
      404
    )

    request(:get, base <> "/catalog?domain=politics", nil, %{}, 422)
    request(:get, base <> "/candidates?domain=film&reader=bad", nil, %{}, 422)
    get = fn -> request(:get, base <> "/candidates?domain=food", nil)["reviews"] end
    assert get.() == []

    body = %{
      intent_id: uuid(),
      version: 0,
      revision: 1,
      domain: "food",
      item_id: "food0",
      sentiment: "like",
      matching_opt_in: true,
      experienced: true,
      disclosure: "self",
      confirmed_aspects: %{"flavor" => "like"}
    }

    request(:put, path, c.token, body, 403)
    request(:put, path, token, Map.put(body, :reader, []), 422)
    request(:put, path, token, %{body | domain: "film"}, 422)
    for _ <- 1..2, do: assert(request(:put, path, token, body)["version"] == 1)
    request(:put, path, token, %{body | intent_id: uuid()}, 409)
    [row] = get.()
    assert row["signature"] && row["signed_document"]["author"] == a.did

    review = fn action, t, v ->
      request(:post, base <> "/moderation/" <> post, t, %{
        action: action,
        reason: "disclosure",
        intent_id: uuid(),
        version: v,
        revision: 1
      })
    end

    review.("hold", c.token, 1)
    assert hd(get.())["pending"]
    review.("appeal", token, 2)

    request(
      :post,
      base <> "/moderation/" <> post,
      c.token,
      %{action: "release", reason: "correction", intent_id: uuid(), version: 3, revision: 1},
      403
    )

    request(:put, path, token, %{body | version: 3, intent_id: uuid(), disclosure: "gift"})
    assert hd(get.())["disclosure"] == "gift"

    paused("TASTE_PAUSE_FOOD", fn ->
      assert get.() == []
      request(:put, path, token, %{body | version: 4, intent_id: uuid()}, 403)
      request(:delete, path, token, %{version: 4, revision: 1, intent_id: uuid()})
    end)

    assert get.() == []
    request(:put, path, token, %{body | version: 4, intent_id: uuid()}, 409)
    assert get.() == []

    paused("TASTE_ASSIST", fn ->
      assert request(:get, base <> "/candidates?domain=food", nil)["assist"]["ambience"]
    end)

    assert request(:get, base <> "/candidates?domain=food", nil)["assist"] == nil
    assert request(:get, path, nil)["review"] == nil
  end

  defp topic(c) do
    t = request(:post, c.base, c.token, draft(), 201)
    {t, c.base <> "/" <> t["id"]}
  end

  test "viewer accepts both production cookie origins and rejects ambiguous origins", c do
    {_, path} = topic(c)
    {:ok, web} = HostedCustody.create_session(c.a, "web", "test")
    key = "CONSENSUS_WEB_ORIGIN"
    previous = System.get_env(key)

    on_exit(fn ->
      if previous, do: System.put_env(key, previous), else: System.delete_env(key)
    end)

    System.put_env(key, "https://elix.cool")

    viewer = fn origins ->
      req =
        conn(:post, path <> "/viewer", "{}")
        |> put_req_header("content-type", "application/json")
        |> put_req_cookie("elix_session", web.token)

      headers = Enum.map(origins, &{"origin", &1}) ++ req.req_headers
      Router.call(%{req | req_headers: headers}, Router.init([])).status
    end

    assert viewer.(["https://elix.cool"]) == 200
    assert viewer.(["https://www.elix.cool"]) == 200
    assert viewer.([]) == 403
    assert viewer.(["https://elix.cool", "https://www.elix.cool"]) == 403

    for origin <- [
          "null",
          "http://www.elix.cool",
          "https://www.elix.cool.example",
          "https://x.elix.cool"
        ] do
      assert viewer.([origin]) == 403
    end

    System.put_env(key, "https://dev.example")
    assert viewer.(["https://dev.example"]) == 200
    assert viewer.(["https://www.elix.cool"]) == 403
  end

  defp cipher(peer, scope, value) do
    {pk, sk} = :crypto.generate_key(:ecdh, :x25519)
    shared = :crypto.compute_key(:ecdh, Base.decode64!(peer), sk, :x25519)
    prk = :crypto.mac(:hmac, :sha256, <<0::256>>, shared)
    aad = "elix:consensus:v1:" <> scope
    k = :crypto.mac(:hmac, :sha256, prk, aad <> <<1>>)
    iv = :crypto.strong_rand_bytes(12)
    {ct, tag} = :crypto.crypto_one_time_aead(:aes_256_gcm, k, iv, <<value>>, aad, true)
    %{iv: Base.encode64(iv), ciphertext: Base.encode64(ct <> tag), epk: Base.encode64(pk)}
  end

  defp vote(t, sid, k, choice, v \\ 0) do
    scope = Enum.join([t["id"], sid, k["participant_key"], v + 1, 1], "/")

    %{
      mode: "consensus_v1",
      consent: true,
      key_id: 1,
      intent_id: uuid(),
      supersedes: v,
      box: cipher(k["peer"], scope, choice)
    }
  end

  test "public source metadata is optional, bounded and tied to the published source URLs", c do
    url = "https://example.com/article"
    other = "https://example.org/second"
    ref = %{url: url, title: "Article", publisher: "News", viewpoint: "Focus on costs"}
    d = Map.merge(draft(), %{source_urls: [url, other], source_references: [ref]})
    t = request(:post, c.base, c.token, d, 201)
    assert t["source_references"] == [Map.new(ref, fn {k, v} -> {to_string(k), v} end)]
    path = c.base <> "/" <> t["id"]
    assert request(:get, path, nil)["source_urls"] == [url, other]
    assert request(:get, path, nil)["source_references"] == t["source_references"]
    assert request(:post, c.base, c.token, d, 201) == t

    for refs <- [
          [%{ref | url: "https://example.net/not-listed"}],
          [ref, ref],
          [%{ref | viewpoint: String.duplicate("x", 1001)}],
          [Map.put(ref, :did, "not-public")],
          nil
        ] do
      invalid = Map.merge(draft(), %{source_urls: [url], source_references: refs})
      request(:post, c.base, c.token, invalid, 422)
    end
  end

  test "a topic inherits one board, references never grant participation, and removed sources disappear", c do
    {writer, token} = account()
    {_stranger, stranger_token} = account()
    source = c.b.hosted_board_id
    target = c.other.hosted_board_id
    old_public = System.get_env("CONSENSUS_PUBLIC_BOARD")
    on_exit(fn ->
      if old_public, do: System.put_env("CONSENSUS_PUBLIC_BOARD", old_public),
        else: System.delete_env("CONSENSUS_PUBLIC_BOARD")
    end)
    System.put_env("CONSENSUS_PUBLIC_BOARD", target)
    post = "relation-" <> uuid()
    body = %{board_id: source, thread_id: post}
    request(:post, "/api/v3/content", token, %{
      entity_type: "thread", entity_id: post,
      payload: %{boardId: source, title: "Discussion", content: "Discuss"}
    }, 201)

    originating = Map.put(draft(), :source_thread_id, post)
    origin = request(:post, c.base, token, originating, 201)
    assert origin["board"] == source
    assert origin["related_threads"] == [%{"board_id" => source, "thread_id" => post}]
    assert request(:post, c.base, token, originating, 201) == origin

    second = "/api/v3/boards/#{target}/deliberations"
    request(:post, second, c.token, Map.put(draft(), :source_thread_id, post), 404)
    topic = request(:post, second, c.token, draft(), 201)
    assert topic["scope"] == "public"
    assert origin["scope"] == "board"
    path = second <> "/" <> topic["id"]
    Repo.update!(Ecto.Changeset.change(c.other, posting_policy: %{"min_post_tier" => 2}))

    request(:post, path <> "/related-threads", nil, body, 401)
    request(:post, path <> "/related-threads", stranger_token, body, 403)
    request(:post, path <> "/related-threads", token, %{body | board_id: target}, 404)
    request(:post, path <> "/related-threads", token, Map.put(body, :tier, 2), 422)
    result = request(:post, path <> "/related-threads", token, body)
    assert result["related_threads"] == origin["related_threads"]
    assert request(:post, path <> "/related-threads", token, body) == result
    linked = request(:get, path, nil)
    assert linked["board"] == target && linked["min_post_tier"] == 2
    assert linked["id"] == topic["id"] && linked["version"] == topic["version"]
    assert request(:post, path <> "/viewer", token, %{})["can_post"] == false
    request(:post, path <> "/response-key", token, %{}, 403)
    [[state]] = Repo.query!("SELECT state FROM consensus_topics WHERE id=$1", [topic["id"]]).rows
    assert hd(state["related_threads"])["proof"]["signed_document"]["author"] == writer.did

    assert request(:delete, path <> "/related-threads", token, body)["related_threads"] == []
    assert request(:delete, path <> "/related-threads", token, body)["related_threads"] == []
    request(:post, path <> "/related-threads", token, body)
    System.put_env("CONSENSUS_BOARDS", target)
    assert request(:get, path, nil)["related_threads"] == []
    request(:get, c.base <> "/" <> origin["id"], nil, %{}, 404)
    System.put_env("CONSENSUS_BOARDS", source <> "," <> target)

    row = AnsibleRelay.HostedContentStore.get("thread", post)
    Repo.update!(Ecto.Changeset.change(row, deleted: true))
    assert request(:get, path, nil)["related_threads"] == []
    assert request(:get, c.base <> "/" <> origin["id"], nil)["related_threads"] == []
    request(:post, path <> "/related-threads", token, body, 404)
  end

  test "atomic creation, board isolation, idempotency, sources and signed tombstone", c do
    d = draft()
    request(:post, c.base, c.token, %{d | seed_statements: ["a", "a", "b"]}, 409)
    assert request(:get, c.base, nil) == []
    t = request(:post, c.base, c.token, d, 201)
    assert request(:post, c.base, c.token, d, 201) == t
    request(:post, c.base, c.token, %{d | title: "changed"}, 409)
    assert length(t["statements"]) == 4
    path = c.base <> "/" <> t["id"]

    request(
      :get,
      String.replace(path, c.b.hosted_board_id, c.other.hosted_board_id),
      nil,
      %{},
      404
    )

    for suffix <- ["", "/report"] do
      legacy =
        request(
          :get,
          String.replace(path, "v3/boards", "v1/forum-host/boards") <> suffix,
          nil,
          %{},
          426
        )

      assert legacy == %{"error" => "upgrade_required", "canonical_url" => t["canonical_url"]}
    end

    assert request(:get, path <> "/legacy", nil)["code"] == "upgrade_required"
    request(:post, path <> "/statements", c.token, %{text: " a ", intent_id: uuid()}, 409)

    request(
      :post,
      path <> "/statements",
      c.token,
      %{text: "new", source_thread_id: uuid(), intent_id: uuid()},
      422
    )

    sid = hd(t["statements"])["id"]

    request(:delete, path <> "/statements/" <> sid, c.token, %{
      expected_version: 1,
      intent_id: uuid()
    })

    assert request(:get, path, nil)["status"] == "frozen"

    [[state]] =
      Repo.query!("SELECT state FROM consensus_topics WHERE id=$1", [t["id"]], log: false).rows

    tomb = hd(state["items"])
    assert tomb["deleted"] && tomb["proof"]["signature"]
    refute tomb["text"]
  end

  test "WebAuthn registration, fresh assertion and receiver-bound readback", c do
    import AnsibleRelay.PasskeyFixture
    original = Application.get_env(:ansible_relay, :client_integrity)

    on_exit(fn ->
      if original,
        do: Application.put_env(:ansible_relay, :client_integrity, original),
        else: Application.delete_env(:ansible_relay, :client_integrity)
    end)

    Application.put_env(:ansible_relay, :client_integrity, enabled: false, allow_dev_bypass: true)
    {t, path} = topic(c)
    base = "/api/v3/auth/passkey/"

    opts =
      request(:post, base <> "register/options", nil, %{
        handle: "p1_test_#{System.unique_integer([:positive])}"
      })

    credential = build_registration_credential(opts["publicKey"]["challenge"])

    reg =
      request(
        :post,
        base <> "register/verify",
        nil,
        %{
          challenge_id: opts["challenge_id"],
          credential: credential.credential,
          client_type: "ios"
        },
        201
      )

    token = reg["session"]["session_token"]
    k = request(:post, path <> "/response-key", token)
    sid = Enum.at(t["statements"], 1)["id"]
    request(:put, path <> "/statements/" <> sid <> "/vote", token, vote(t, sid, k, 0))
    {pk, _} = :crypto.generate_key(:ecdh, :x25519)
    receiver = Base.encode64(pk)
    challenge = request(:post, path <> "/reauth", token, %{receiver: receiver})
    body = Map.merge(challenge, %{"receiver" => receiver, "reauth_proof" => "new_session"})
    login = request(:post, base <> "login/options", nil)

    proof =
      build_assertion_credential(
        credential.cred_id,
        credential.priv_key,
        login["publicKey"]["challenge"],
        1
      )

    fresh =
      request(:post, base <> "login/verify", nil, %{
        challenge_id: login["challenge_id"],
        credential: proof,
        client_type: "ios"
      })["session"]["session_token"]

    request(
      :post,
      path <> "/responses/mine",
      fresh,
      Map.put(body, "receiver", Base.encode64(:crypto.strong_rand_bytes(32))),
      403
    )

    assert [%{"statement_id" => ^sid, "box" => _}] =
             request(:post, path <> "/responses/mine", fresh, body)["responses"]
  end

  test "encrypted voting, version conflicts, reauthorization, reclassification and withdrawal",
       c do
    {t, path} = topic(c)
    k = request(:post, path <> "/response-key", c.token)
    sid = Enum.at(t["statements"], 1)["id"]
    vpath = path <> "/statements/" <> sid <> "/vote"
    p = vote(t, sid, k, 1)
    request(:put, vpath, c.token, Map.put(p, :stance, "agree"), 422)
    receipt = request(:put, vpath, c.token, p)
    assert request(:put, vpath, c.token, p) == receipt
    request(:put, vpath, c.token, vote(t, sid, k, 0), 409)
    {:ok, _} = HostedQualifications.grant(c.a.did, "passport_nfc", 2)
    viewer = request(:post, path <> "/viewer", c.token)
    assert viewer["reconfirm"] == [sid]
    refute sid in viewer["queue"]
    request(:put, vpath, c.token, vote(t, sid, k, 2, 1))
    {pk, _} = :crypto.generate_key(:ecdh, :x25519)
    receiver = Base.encode64(pk)
    challenge = request(:post, path <> "/reauth", c.token, %{receiver: receiver})
    body = Map.merge(challenge, %{"receiver" => receiver, "reauth_proof" => "new_session"})
    request(:post, path <> "/responses/mine", c.token, body, 403)
    {:ok, new} = HostedCustody.create_session(c.a, "ios", "test")

    assert [%{"box" => %{"ciphertext" => _}, "version" => 2}] =
             request(:post, path <> "/responses/mine", new.token, body)["responses"]

    request(:post, path <> "/responses/mine", new.token, body, 403)
    Consensus.tick(System.system_time(:second) + 901)
    assert request(:get, path <> "/report", nil)["status"] == "insufficient"
    {:ok, _} = HostedQualifications.invalidate(c.a.did, "passport_nfc", "suspended")
    assert request(:get, path <> "/report", nil)["status"] == "recomputing"
    request(:put, vpath, c.token, vote(t, sid, k, 1, 2), 403)
    request(:delete, vpath, c.token, %{supersedes: 2, intent_id: uuid()})
    assert request(:put, vpath, c.token, p) == receipt
    assert request(:post, path <> "/viewer", new.token)["answered"] == []
  end

  test "surge thresholds, quiet rearm and time limit" do
    start = 10_000
    history = for i <- 1..8, _ <- 1..10, do: start - 900 * i
    assert Clock.surge?(history ++ List.duplicate(start, 40), 0, start)
    refute Clock.surge?(history ++ List.duplicate(start, 39), 0, start)
    refute Clock.surge?(List.duplicate(start, 59), start - 60, start)
    burst = Map.new(1..60, &{&1, start})

    t = %{
      "created" => start - 60,
      "first" => %{"all_accounts" => burst},
      "armed" => true,
      "quiet" => 0,
      "audit" => []
    }

    review = Clock.review(t, start)
    assert Clock.review(review, start + 300)["review"] == start
    ended = Clock.review(review, start + 86400)
    refute ended["review"]
    refute Clock.review(ended, start + 86700)["armed"]

    assert Clock.review(ended, start + 86700)
           |> Clock.review(start + 87000)
           |> Map.fetch!("armed")
  end

  test "limits, duplicate review, independent appeal and close", c do
    {t, path} = topic(c)
    {other, token} = account()

    for n <- 1..3,
        do:
          request(
            :post,
            path <> "/statements",
            token,
            %{intent_id: uuid(), text: "idea #{n}"},
            201
          )

    {:ok, second} = HostedCustody.create_session(other, "web", "test")
    request(:post, path <> "/statements", second.token, %{intent_id: uuid(), text: "fourth"}, 429)
    topic = request(:get, path, nil)
    target = List.last(topic["statements"])["id"]

    act = fn who, action, id, extra, status ->
      version = request(:get, path, nil)["version"]

      request(
        :post,
        path <> "/moderation",
        who,
        Map.merge(
          %{
            action: action,
            target_id: id,
            expected_version: version,
            intent_id: uuid(),
            reason_code: "policy"
          },
          extra
        ),
        status
      )
    end

    act.(token, "remove", target, %{}, 403)
    act.(c.token, "remove", target, %{}, 200)
    appeal = act.(token, "appeal", target, %{}, 200)
    act.(c.token, "restore", target, %{case_id: appeal["id"]}, 403)
    {moderator, mod_token} = account()

    Repo.update!(
      Ecto.Changeset.change(c.b, moderation_policy: %{"moderators" => [moderator.did]})
    )

    act.(mod_token, "restore", target, %{case_id: appeal["id"]}, 200)
    act.(c.token, "freeze", t["id"], %{}, 200)
    request(:post, path <> "/response-key", token, %{}, 409)
    Consensus.tick()
    act.(c.token, "publish", t["id"], %{}, 200)
    act.(c.token, "archive", t["id"], %{}, 200)
    final = request(:get, path, nil)
    assert final["status"] == "archived"
    refute String.contains?(Jason.encode!(final), "did:elix")
  end

  test "safe report shared by list, detail and export; single withdrawal invalidates it", c do
    {t, path} = topic(c)
    [anchor, s | _] = t["statements"]

    voters =
      for n <- 0..119 do
        {a, token} = account()
        {:ok, _} = HostedQualifications.grant(a.did, "passport_nfc", 2)
        k = request(:post, path <> "/response-key", token)

        for {i, ch} <- [{anchor, div(n, 60)}, {s, if(rem(n, 60) < 45, do: 0, else: 1)}] do
          request(
            :put,
            path <> "/statements/" <> i["id"] <> "/vote",
            token,
            vote(t, i["id"], k, ch)
          )
        end

        token
      end

    Consensus.tick(System.system_time(:second) + 300)
    assert request(:get, path <> "/report", nil)["status"] == "under_review"

    request(:post, path <> "/moderation", c.token, %{
      action: "review_release",
      target_id: t["id"],
      intent_id: uuid(),
      expected_version: 1,
      reason_code: "review"
    })

    Consensus.tick(System.system_time(:second) + 901)
    report = request(:get, path <> "/report", nil)
    assert report["status"] == "ready"
    assert Enum.any?(report["items"], &(&1["classification"] == "cross_group_agree"))
    assert report == hd(request(:get, c.base, nil))["report"]

    assert report ==
             request(:post, path <> "/exports", c.token, %{
               kind: "aggregates",
               cohort: "verified_human"
             })

    changed = List.last(voters)
    key = request(:post, path <> "/response-key", changed)

    request(
      :put,
      path <> "/statements/" <> s["id"] <> "/vote",
      changed,
      vote(t, s["id"], key, 0, 1)
    )

    Consensus.tick(System.system_time(:second) + 1802)
    held = request(:get, path <> "/report", nil)
    assert held["as_of"] == report["as_of"]
    assert held["items"] == report["items"]
    assert held["reason_codes"] == ["pending_changes"]

    request(:delete, path <> "/statements/" <> s["id"] <> "/vote", hd(voters), %{
      intent_id: uuid(),
      supersedes: 1
    })

    assert request(:get, path, nil)["report"]["status"] == "recomputing"
    Consensus.tick(System.system_time(:second) + 2703)
    assert request(:get, path, nil)["report"]["status"] == "insufficient"
  end

  test "outage denies new votes, keeps withdrawal and version-only tombstones", c do
    {t, path} = topic(c)
    sid = Enum.at(t["statements"], 1)["id"]
    k = request(:post, path <> "/response-key", c.token)
    vote_path = path <> "/statements/" <> sid <> "/vote"
    request(:put, vote_path, c.token, vote(t, sid, k, 1))
    socket = System.fetch_env!("CONSENSUS_SOCKET")

    try do
      System.delete_env("CONSENSUS_SOCKET")
      assert request(:post, path <> "/viewer", c.token)["queue_unavailable"]
      request(:put, vote_path, c.token, vote(t, sid, k, 0, 1), 503)
      request(:delete, vote_path, c.token, %{supersedes: 1, intent_id: uuid()})

      assert [[nil, nil, 2]] ==
               Repo.query!(
                 "SELECT box,tier,version FROM consensus_responses WHERE topic=$1",
                 [t["id"]],
                 log: false
               ).rows

      Consensus.tick(System.system_time(:second) + 901)
      assert request(:get, path <> "/report", nil)["status"] == "unavailable"
    after
      System.put_env("CONSENSUS_SOCKET", socket)
    end

    assert File.exists?(Path.join(c.key_dir, t["id"]))
    System.delete_env("CONSENSUS_BOARDS")
    Consensus.tick(System.system_time(:second) + 86400 * 91)
    refute File.exists?(Path.join(c.key_dir, t["id"]))

    assert Repo.query!("SELECT count(*) FROM consensus_responses WHERE topic=$1", [t["id"]]).rows ==
             [[0]]
  end

  test "multiple authors, cross-device caps, pass exclusion, retry and freeze boundary", c do
    {t, path} = topic(c)

    tokens =
      for _ <- 1..2 do
        {_, token} = account()

        for n <- 1..3,
            do:
              request(
                :post,
                path <> "/statements",
                token,
                %{intent_id: uuid(), text: "idea #{n} #{uuid()}"},
                201
              )

        token
      end

    {:ok, second} = HostedCustody.create_session(c.a, "ios", "test")

    for n <- 1..2,
        do:
          request(
            :post,
            path <> "/statements",
            c.token,
            %{intent_id: uuid(), text: "mine #{n}"},
            201
          )

    # Shared sandbox serializes SQL on one connection, just like the topic lock.
    attempts =
      for token <- [c.token, second.token],
          do:
            Task.async(fn ->
              conn(
                :post,
                path <> "/statements",
                Jason.encode!(%{intent_id: uuid(), text: uuid()})
              )
              |> put_req_header("content-type", "application/json")
              |> put_req_header("authorization", "Bearer " <> token)
              |> Router.call(Router.init([]))
              |> Map.fetch!(:status)
            end)

    assert Enum.sort(Task.await_many(attempts)) == [201, 429]

    [[state]] =
      Repo.query!("SELECT state FROM consensus_topics WHERE id=$1", [t["id"]], log: false).rows

    viewer = request(:post, path <> "/viewer", c.token)
    queue = viewer["queue"]
    assert viewer["anchor_slot"] in 0..2
    assert request(:post, path <> "/viewer", c.token)["anchor_slot"] == viewer["anchor_slot"]
    assert length(Enum.uniq(for i <- state["items"], i["id"] in queue, do: i["author"])) == 3
    sid = hd(queue)
    k = request(:post, path <> "/response-key", c.token)
    vp = path <> "/statements/" <> sid <> "/vote"

    for n <- 0..11 do
      p = vote(t, sid, k, 2, n)
      result = request(:put, vp, c.token, p)
      assert result == request(:put, vp, second.token, p)
    end

    request(:put, vp, second.token, vote(t, sid, k, 1, 12), 429)
    refute sid in request(:post, path <> "/viewer", c.token)["queue"]
    Consensus.tick(state["end"])
    request(:post, path <> "/statements", hd(tokens), %{intent_id: uuid(), text: "late"}, 409)
    request(:delete, vp, c.token, %{intent_id: uuid(), supersedes: 12})
    assert request(:get, path, nil)["status"] == "frozen"
  end

  defp paused(name, fun) do
    previous = System.get_env(name)
    System.put_env(name, "1")

    try do
      fun.()
    after
      if previous, do: System.put_env(name, previous), else: System.delete_env(name)
    end
  end

  test "P2 rollback controls remain independent and preserve withdrawal", c do
    {t, path} = topic(c)
    sid = Enum.at(t["statements"], 1)["id"]
    vp = path <> "/statements/" <> sid <> "/vote"
    {:ok, _} = HostedQualifications.grant(c.a.did, "passport_nfc", 2)
    k = request(:post, path <> "/response-key", c.token)

    paused("CONSENSUS_PAUSE_CREATE", fn ->
      assert request(:post, c.base, c.token, draft(), 503)["code"] == "pilot_paused"
      request(:put, vp, c.token, vote(t, sid, k, 1))
    end)

    paused("CONSENSUS_PAUSE_RESPONSES", fn ->
      request(:put, vp, c.token, vote(t, sid, k, 0, 1), 503)
      request(:post, path <> "/response-key", c.token, %{}, 503)
      request(:post, path <> "/statements", c.token, %{intent_id: uuid(), text: "new"}, 503)
      request(:delete, vp, c.token, %{intent_id: uuid(), supersedes: 1})
    end)

    count = fn ->
      Repo.query!("SELECT count(*) FROM consensus_cache WHERE topic=$1", [t["id"]], log: false).rows
    end

    time = System.system_time(:second) + 901

    paused("CONSENSUS_PAUSE_PUBLISH", fn ->
      request(:put, vp, c.token, vote(t, sid, k, 1, 2))
      Consensus.tick(time)
      assert count.() == [[0]]
    end)

    Consensus.tick(time)
    assert count.() == [[1]]
    result = request(:get, path <> "/report", nil)

    paused("TASTE_PAUSE_MATCHING", fn ->
      assert %{"paused" => true, "reviews" => []} =
               request(
                 :get,
                 "/api/v3/boards/#{c.b.hosted_board_id}/taste/candidates?domain=food",
                 nil
               )

      assert result == request(:get, path <> "/report", nil)
      assert count.() == [[1]]
    end)

    {:ok, _} = HostedQualifications.invalidate(c.a.did, "passport_nfc", "revoked")
    assert count.() == [[0]]
    assert request(:get, path <> "/report", nil)["status"] == "recomputing"
    Consensus.tick(time + 901)
    assert count.() == [[1]]

    paused("CONSENSUS_PAUSE_PUBLISH", fn ->
      assert {:ok, :ok} = Consensus.purge(c.b.hosted_board_id)
      assert count.() == [[0]]
      assert request(:get, path <> "/report", nil)["items"] == []
      request(:delete, vp, c.token, %{intent_id: uuid(), supersedes: 3})
    end)

    assert request(:post, path <> "/viewer", c.token)["answered"] == []

    assert AnsibleRelay.Metrics.render() |> IO.iodata_to_binary() =~
             "elix_consensus_snapshot_seconds"
  end

  test "P2 private calls are no-store and public, logs and exports omit private material", c do
    import ExUnit.CaptureLog
    {t, path} = topic(c)
    sid = Enum.at(t["statements"], 1)["id"]
    k = request(:post, path <> "/response-key", c.token)
    v = vote(t, sid, k, 1)
    text = "synthetic-" <> uuid()

    logs =
      capture_log(fn ->
        request(:put, path <> "/statements/" <> sid <> "/vote", c.token, v)

        request(:post, path <> "/replies", c.token, %{
          statement_id: sid,
          text: text,
          intent_id: uuid()
        })

        r =
          conn(:post, path <> "/viewer", "{}")
          |> put_req_header("content-type", "application/json")
          |> put_req_header("authorization", "Bearer " <> c.token)
          |> Router.call(Router.init([]))

        assert "private, no-store" in get_resp_header(r, "cache-control")

        request(
          :post,
          path <> "/exports",
          c.token,
          %{kind: "matrix", cohort: "all_accounts"},
          403
        )

        for public <- [
              request(:get, path, nil),
              request(:get, c.base, nil),
              request(:post, path <> "/exports", c.token, %{
                kind: "aggregates",
                cohort: "all_accounts"
              })
            ] do
          refute String.contains?(Jason.encode!(public), [
                   k["participant_key"],
                   v.box.ciphertext,
                   c.token,
                   "participant_key",
                   "ciphertext"
                 ])
        end
      end)

    refute String.contains?(logs, [text, k["participant_key"], v.box.ciphertext, c.token])
  end

  def stop_before_commit(_, _, _, parent) do
    send(parent, {:prepared, self()})

    receive do
      :resume -> :ok
    after
      5000 -> raise "missing release"
    end
  end

  test "P2 withdrawal between calculation and publication defeats the stale worker", c do
    {t, path} = topic(c)
    sid = Enum.at(t["statements"], 1)["id"]
    vp = path <> "/statements/" <> sid <> "/vote"
    key = request(:post, path <> "/response-key", c.token)
    request(:put, vp, c.token, vote(t, sid, key, 1))
    name = make_ref()

    :ok =
      :telemetry.attach(
        name,
        [:elix, :consensus, :before_commit],
        &__MODULE__.stop_before_commit/4,
        self()
      )

    on_exit(fn -> :telemetry.detach(name) end)
    worker = Task.async(fn -> Consensus.tick(System.system_time(:second) + 901) end)
    assert_receive {:prepared, pid}, 3000
    request(:delete, vp, c.token, %{intent_id: uuid(), supersedes: 1})
    send(pid, :resume)
    Task.await(worker)
    assert request(:get, path <> "/report", nil)["status"] == "recomputing"

    assert Repo.query!("SELECT count(*) FROM consensus_snapshots WHERE topic=$1", [t["id"]]).rows ==
             [[0]]

    assert Repo.query!("SELECT count(*) FROM consensus_cache WHERE topic=$1", [t["id"]]).rows == [
             [0]
           ]
  end

  if System.get_env("CONSENSUS_LOAD") == "1" do
    @tag timeout: 600_000
    test "P2 full encrypted workload", c do
      {topic, path} = topic(c)
      id = topic["id"]
      [[t]] = Repo.query!("SELECT state FROM consensus_topics WHERE id=$1", [id], log: false).rows
      [anchor, first | _] = t["items"]
      items = [anchor | for(i <- 1..200, do: %{first | "id" => uuid(), "text" => "item #{i}"})]
      # Non-login synthetic accounts. Only current grants and sealed responses enter the workload.
      assert Repo.query!(
               """
               INSERT INTO hosted_accounts(id,did,handle,auth_method,auth_subject_hash,custody_class,trust_tier,verified_attributes,verification_grants,public_key_hex,key_version,genesis_commitment,inserted_at,updated_at)
               SELECT gen_random_uuid(),'did:p2:'||i,'p2_load_'||i,'email','p2_load_'||i,'hosted_custody',2,'{}',
               '{"passport_nfc":{"tier":2,"status":"active","expires_at":null}}'::jsonb,'fixture',1,'{}',now(),now()
               FROM generate_series(1,10000) i
               """,
               [],
               log: false
             ).num_rows == 10000

      keys =
        for i <- 1..10000 do
          did = "did:p2:#{i}"

          k =
            :crypto.mac(
              :hmac,
              :sha256,
              System.fetch_env!("CONSENSUS_INDEX_KEY"),
              "elix:consensus:v1:" <> id <> ":" <> did
            )
            |> Base.encode16(case: :lower)

          {k, did}
        end

      Repo.query!(
        "UPDATE consensus_topics SET state=$1 WHERE id=$2",
        [%{t | "items" => items, "members" => Map.new(keys)}, id],
        log: false
      )

      all = List.to_tuple(Enum.map(items, & &1["id"]))

      keys
      |> Enum.with_index()
      |> Enum.chunk_every(50)
      |> Task.async_stream(
        fn batch ->
          for {{key, _}, n} <- batch, j <- 0..49 do
            index = if j <= 30, do: j, else: 31 + rem(n * 19 + j - 31, 170)
            sid = elem(all, index)
            choice = if j == 0, do: rem(n, 2), else: if(rem(div(n, 2), 4) == 0, do: 1, else: 0)
            box = cipher(t["peer"], Enum.join([id, sid, key, 1, 1], "/"), choice)
            %{topic: id, participant: key, sid: sid, version: 1, tier: 2, box: box}
          end
        end,
        timeout: 60_000,
        max_concurrency: 6,
        ordered: false
      )
      |> Enum.each(fn {:ok, rows} ->
        {2500, nil} = Repo.insert_all("consensus_responses", rows, log: false)
      end)

      IO.puts("P2 seeded")
      {us, _} = :timer.tc(fn -> Consensus.tick(System.system_time(:second) + 901) end)
      [[1]] = Repo.query!("SELECT count(*) FROM consensus_cache WHERE topic=$1", [id]).rows

      times =
        for _round <- 1..3, reduce: [] do
          acc ->
            tasks =
              for _ <- 1..50 do
                Task.async(fn ->
                  receive do
                    :go ->
                      {elapsed, r} = :timer.tc(fn -> request(:get, path <> "/report", nil) end)

                      assert r["participant_count"] == 10000 && length(r["items"]) == 200 &&
                               r["status"] == "ready"

                      elapsed
                  end
                end)
              end

            Enum.each(tasks, &send(&1.pid, :go))
            Task.await_many(tasks, 30000) ++ acc
        end

      p95 = Enum.at(Enum.sort(times), 142)

      IO.puts(
        "P2 recompute_ms=#{us / 1000} p95_ms=#{p95 / 1000} max_ms=#{Enum.max(times) / 1000}"
      )

      assert us <= 300_000_000 && p95 <= 500_000
    end
  end

  if System.get_env("CONSENSUS_CHROME") == "1" do
    test "Chrome SSR, encrypted web writes and native session share one account", c do
      {_, path} = topic(c)
      {:ok, web} = HostedCustody.create_session(c.a, "web", "test")
      prev = System.get_env("CONSENSUS_WEB_ORIGIN")

      on_exit(fn ->
        if prev,
          do: System.put_env("CONSENSUS_WEB_ORIGIN", prev),
          else: System.delete_env("CONSENSUS_WEB_ORIGIN")
      end)

      port =
        Port.open({:spawn_executable, System.find_executable("node")}, [
          :binary,
          :exit_status,
          {:line, 4096},
          args: ["../../tools/consensus_p1/e2e.mjs"]
        ])

      relay = "http://127.0.0.1:#{Application.fetch_env!(:ansible_relay, :port)}"

      Port.command(
        port,
        Jason.encode!(%{
          relay: relay,
          token: web.token,
          path: String.replace_prefix(path, "/api/v3", "")
        }) <> "\n"
      )

      assert_receive {^port, {:data, {:eol, origin}}}, 5000
      System.put_env("CONSENSUS_WEB_ORIGIN", origin)
      Port.command(port, "go\n")
      assert_receive {^port, {:data, {:eol, "ok"}}}, 15000
      assert_receive {^port, {:exit_status, 0}}, 5000
      assert length(request(:post, path <> "/viewer", c.token)["answered"]) == 3

      native =
        Port.open({:spawn_executable, System.find_executable("dart")}, [
          :binary,
          :exit_status,
          {:line, 4096},
          cd: "../../ansible_node/app",
          args: ["tool/consensus_p1.dart"]
        ])

      Port.command(native, Jason.encode!(%{relay: relay, path: path, token: c.token}) <> "\n")
      assert_receive {^native, {:data, {:eol, "reauth"}}}, 8000
      {:ok, fresh} = HostedCustody.create_session(c.a, "ios", "test")
      Port.command(native, fresh.token <> "\n")
      assert_receive {^native, {:data, {:eol, "ok"}}}, 8000
      assert_receive {^native, {:exit_status, 0}}, 5000

      assert request(:post, path <> "/viewer", web.token)["versions"]
             |> Map.values()
             |> Enum.sort() == [1, 1, 2]
    end
  end

  if System.get_env("PILOT_LOAD") == "1" do
    @tag timeout: 180_000
    test "P67 full public pilot reads", c do
      id = c.b.hosted_board_id
      previous = System.get_env("COMPANION_BOARDS")

      on_exit(fn ->
        if previous,
          do: System.put_env("COMPANION_BOARDS", previous),
          else: System.delete_env("COMPANION_BOARDS")
      end)

      System.put_env("COMPANION_BOARDS", id)
      # Only the read path is timed. Synthetic publications carry realistic field sizes.
      Repo.query!(
        """
        INSERT INTO hosted_contents(publication_id,entity_type,entity_id,author_did,author_handle,board_id,payload,signed_document,signature,signature_format,public_key_hex,created_at,inserted_at,updated_at)
        SELECT 'pub-'||i,'thread','sample-'||i,'did:example:'||i,'reader'||i,$1,
          jsonb_build_object('title','Public pilot review '||i),'{}','fixture','fixture','fixture',now(),now(),now()
        FROM generate_series(1,1000) i
        """,
        [id],
        log: false
      )

      Repo.query!(
        """
        INSERT INTO taste_reviews(board,post,state)
        SELECT $1,'sample-'||i,doc || jsonb_build_object('signed_document',doc,'signature',repeat('a',88),'public_key',repeat('b',64))
        FROM generate_series(1,1000) i CROSS JOIN LATERAL (
          SELECT jsonb_build_object('domain',CASE WHEN i<=500 THEN 'food' ELSE 'film' END,
          'item_id',CASE WHEN i<=500 THEN 'food0' ELSE 'film0' END,'revision',1,'version',1,'at',1700000000000,
          'publication_id','pub-'||i,'author','did:example:'||i,'post_id','sample-'||i,
          'sentiment','like','experienced',true,'disclosure','self','confirmed_aspects','{}'::jsonb,'matching_opt_in',true) AS doc
        ) signed
        """,
        [id],
        log: false
      )

      Repo.query!(
        """
        INSERT INTO hosted_contents(publication_id,entity_type,entity_id,author_did,board_id,payload,signed_document,signature,signature_format,public_key_hex,created_at,inserted_at,updated_at)
        SELECT 'react-'||i,'reaction','reaction-'||i,'did:example:reactor-'||i,$1,
          jsonb_build_object('targetId','sample-'||(((i-1)%1000)+1)),'{}','fixture','fixture','fixture',now(),now(),now()
        FROM generate_series(1,10000) i
        """,
        [id],
        log: false
      )

      # Exclude unverified engagement, and keep the public target index usable.
      Repo.query!(
        """
        INSERT INTO hosted_contents(publication_id,entity_type,entity_id,author_did,board_id,payload,signed_document,signature,signature_format,public_key_hex,created_at,inserted_at,updated_at,sig_verified)
        VALUES ('bad','reaction','bad','did:example:bad',$1,'{"targetId":"sample-1"}','{}','fixture','fixture','fixture',now(),now(),now(),false)
        """,
        [id],
        log: false
      )

      Repo.query!("ANALYZE hosted_contents", [], log: false)
      Repo.query!("ANALYZE taste_reviews", [], log: false)

      members =
        Map.new(1..50, fn i ->
          {"did:example:member#{i}", %{handle: "member#{i}", confirmed: rem(i, 2) == 0}}
        end)

      until = System.system_time(:second) + 3600

      state = %{
        version: 51,
        revision: 1,
        publication: "pub-1",
        until: until,
        event: %{domain: "film", area: "北部", period: "晚上", until: until, members: members}
      }

      Repo.query!(
        "INSERT INTO companion_events(board,post,state) VALUES ($1,'sample-1',$2)",
        [id, state],
        log: false
      )

      base = "/api/v3/boards/#{id}"

      for domain <- ~w(food film) do
        measure_pilot(domain, base <> "/taste/candidates?domain=" <> domain, fn r ->
          assert r["complete"] && length(r["reviews"]) == 500
          assert Enum.all?(r["reviews"], &(&1["domain"] == domain and &1["likes"] == 10))
        end)
      end

      measure_pilot("activity", base <> "/companions/sample-1", fn r ->
        assert map_size(r["event"]["members"]) == 50
      end)
    end

    defp measure_pilot(name, path, check) do
      {single, result} = :timer.tc(fn -> request(:get, path, nil) end)
      check.(result)
      IO.puts("P67 #{name} first_ms=#{single / 1000}")
      assert single <= 500_000

      times =
        Enum.flat_map(1..3, fn _ ->
          jobs =
            for _ <- 1..50 do
              Task.async(fn ->
                receive do
                  :go ->
                    {elapsed, result} = :timer.tc(fn -> request(:get, path, nil) end)
                    check.(result)
                    elapsed
                end
              end)
            end

          Enum.each(jobs, &send(&1.pid, :go))
          Task.await_many(jobs, 30000)
        end)
        |> Enum.sort()

      p95 = Enum.at(times, 142)

      IO.puts(
        "P67 #{name} n=#{length(times)} p50_ms=#{Enum.at(times, 74) / 1000} p95_ms=#{p95 / 1000} max_ms=#{List.last(times) / 1000}"
      )

      assert p95 <= 500_000
    end
  end
end
