defmodule AnsibleRelay.Consensus do
  @moduledoc "Opt-in first-party hosted deliberations. One topic row serializes writes and publication."
  import Plug.Conn
  import Ecto.Query

  alias AnsibleRelay.{
    Repo,
    HostedCustody,
    HostedQualifications,
    HostedContentStore
  }

  alias AnsibleRelay.PublicBoardAccess
  import AnsibleRelay.PublicBoardAccess, only: [auth: 1, minimum: 1, allowed?: 2]
  alias AnsibleRelay.Db.{HostedAccount, HostedContent}
  alias AnsibleRelay.ForumHost.{PostingGate, Moderation}
  alias AnsibleRelay.Consensus.{Clock, Stats, Witness}

  @cohorts ~w(verified_human all_accounts)
  @retention 90 * 86400
  @public ~w(id board title prompt context source_urls source_references closes_at export_mode version created status audit mode host ai_assisted)
  defp now, do: System.system_time(:second)
  defp iso(sec), do: DateTime.from_unix!(sec) |> DateTime.to_iso8601()
  defp uuid, do: Ecto.UUID.generate()

  defp require!(ok, status \\ 422, code \\ "invalid_statement", extra \\ %{}) do
    unless ok, do: Repo.rollback({status, code, extra})
  end

  defp sql(q, args), do: Repo.query!(q, args, log: false).rows

  defp hash(x),
    do:
      :crypto.hash(:sha256, :erlang.term_to_binary(x, [:deterministic]))
      |> Base.encode16(case: :lower)

  defp key(topic, did),
    do:
      :crypto.mac(
        :hmac,
        :sha256,
        System.fetch_env!("CONSENSUS_INDEX_KEY"),
        "elix:consensus:v1:" <> topic <> ":" <> did
      )
      |> Base.encode16(case: :lower)

  def boards do
    if byte_size(System.get_env("CONSENSUS_INDEX_KEY", "")) >= 32,
      do: String.split(System.get_env("CONSENSUS_BOARDS", ""), ",", trim: true),
      else: []
  end

  @public_id "elix:public"
  def public_id, do: @public_id

  # Shared policy shape for eligibility and statistics. No forum board or inherited moderators.
  defp scopes do
    if System.get_env("PUBLIC_DELIBERATIONS") == "1" and
         byte_size(System.get_env("CONSENSUS_INDEX_KEY", "")) >= 32,
       do: [@public_id | boards()],
       else: boards()
  end

  defp board(@public_id) do
    if @public_id in scopes() do
      %AnsibleRelay.Db.ForumHostBoard{
        hosted_board_id: @public_id,
        title: "公共審議",
        posting_policy: %{"min_post_tier" => 1, "deliberation_creation" => "moderators"}
      }
    end
  end

  defp board(id), do: PublicBoardAccess.board(id, boards())

  defp moderator?(%{hosted_board_id: @public_id}, a),
    do:
      is_binary(a.id) and
        a.id in String.split(System.get_env("PUBLIC_DELIBERATION_HOSTS", ""), ",", trim: true)

  defp moderator?(b, a), do: Moderation.moderator?(a.did, b)
  defp creator?(_, %{hosted_board_id: @public_id} = b, a), do: moderator?(b, a)

  defp creator?(conn, b, a),
    do: PostingGate.authorize_deliberation_creation(conn, b, a.did) == :ok

  # A board label never grants access to the independent public host role.
  defp scope(%{hosted_board_id: @public_id}), do: "public"
  defp scope(b) do
    if @public_id not in scopes() and b.hosted_board_id == System.get_env("CONSENSUS_PUBLIC_BOARD"),
      do: "public",
      else: "board"
  end

  defp public_thread(%{hosted_board_id: @public_id}, _), do: nil
  defp public_thread(b, id) when is_binary(id) do
    with thread when not is_nil(thread) <- HostedContentStore.get("thread", id),
         true <- !thread.deleted && thread.sig_verified && thread.visibility == "public" &&
                   thread.board_id == b.hosted_board_id,
         [visible] <- Moderation.overlay_ops([thread]),
         false <- Map.get(visible, :removed, false) do
      visible
    else
      _ -> nil
    end
  end

  defp public_thread(_, _), do: nil

  defp public_related(t) do
    links = Enum.reject(Map.get(t, "related_threads", []), & &1["deleted"])

    if links == [] do
      []
    else
      # Batch source records and moderation overlays; avoid one query per link.
      readable = links |> Enum.map(& &1["board_id"]) |> Enum.uniq()
      |> Enum.filter(&board/1) |> MapSet.new()
      ids = links |> Enum.map(& &1["thread_id"]) |> Enum.uniq()
      visible =
        Repo.all(from(c in HostedContent,
          where: c.entity_type == "thread" and c.entity_id in ^ids and
            not c.deleted and c.sig_verified and c.visibility == "public"))
        |> Moderation.overlay_ops()
        |> Enum.reject(&Map.get(&1, :removed, false))
        |> MapSet.new(&{&1.board_id, &1.entity_id})

      for link <- links,
          MapSet.member?(readable, link["board_id"]),
          MapSet.member?(visible, {link["board_id"], link["thread_id"]}),
          do: Map.take(link, ~w(board_id thread_id))
    end
  end

  defp relation(a, t, b, thread, deleted) do
    doc = %{"board_id" => b.hosted_board_id, "thread_id" => thread, "deleted" => deleted}
    Map.put(doc, "proof", sign(a, t, doc))
  end

  # A reference belongs to the source thread. It never changes the target
  # board, topic identity, vote state, or participation privileges.
  defp relate(conn, t, target, method, p, a) do
    require!(Enum.sort(Map.keys(p)) == ~w(board_id thread_id))
    source = board(text(p["board_id"], 128))
    id = text(p["thread_id"], 128)
    require!(source, 404, "not_found")
    thread = public_thread(source, id)
    require!(thread, 404, "not_found")

    source_editor = thread.author_did == a.did || Moderation.moderator?(a.did, source)
    target_moderator = method == "DELETE" && Moderation.moderator?(a.did, target)
    require!(
      (source_editor && (method == "DELETE" ||
        (allowed?(a, source) && PostingGate.authorize_board_post(conn, source, a.did) == :ok &&
         Moderation.authorize_thread_post(id) == :ok))) ||
      (target_moderator && allowed?(a, target)),
      403, "board_restricted"
    )

    links = Map.get(t, "related_threads", [])
    same = fn link -> link["board_id"] == source.hosted_board_id && link["thread_id"] == id end
    existing = Enum.find(links, same)
    deleted = method == "DELETE"

    if deleted && is_nil(existing) do
      %{related_threads: public_related(t)}
    else
      if existing && (!!existing["deleted"] == deleted) do
        %{related_threads: public_related(t)}
      else
        require!(existing || length(links) < 50, 409, "relation_limit")
        link = relation(a, t, source, id, deleted)
        updated = Map.put(t, "related_threads", [link | Enum.reject(links, same)]) |> save()
        %{related_threads: public_related(updated)}
      end
    end
  end

  defp rules(b),
    do: %{
      "creation" => PostingGate.deliberation_creation_role(b),
      "min_participants" => max(30, b.posting_policy["min_report_participants"] || 30),
      "min_group" => max(10, b.posting_policy["min_group_size"] || 10),
      "attributes" => b.posting_policy["required_attributes"] || []
    }

  def call(conn, id, path) do
    conn =
      conn
      |> fetch_query_params()
      |> put_resp_header("cache-control", "private, no-store")
      |> put_resp_content_type("application/json")

    result =
      Repo.transaction(
        fn ->
          if id == nil do
            %{
              boards:
                for(
                  i <- scopes(),
                  b = board(i),
                  b != nil,
                  do: %{
                    id: i,
                    title: b.title,
                    scope: scope(b),
                    rules: rules(b),
                    min_post_tier: minimum(b),
                    editorial: System.get_env("CONSENSUS_EDITORIAL_BOARD") == i,
                    standalone: i == @public_id,
                    topics: if(path == ["featured"], do: featured(b), else: list(b))
                  }
                )
            }
          else
            b = board(id)
            require!(b, 404, "not_found")
            dispatch(conn, b, path, conn.method, conn.body_params)
          end
        end,
        timeout: 60_000
      )

    case result do
      {:ok, data} ->
        send_resp(
          conn,
          if(conn.method == "POST" and (path == [] or match?([_, "statements"], path)),
            do: 201,
            else: 200
          ),
          Jason.encode!(data)
        )

      {:error, {status, code, extra}} ->
        action =
          case code do
            "login_required" -> "login"
            "tier_required" -> "verify_qualification"
            "reauth_required" -> "reauthenticate"
            "stale_vote_intent" -> "refresh_mine"
            "encrypted_response_required" -> "upgrade_client"
            _ -> if status in [429, 503], do: "retry", else: "refresh"
          end

        send_resp(
          conn,
          status,
          Jason.encode!(
            Map.merge(%{code: code, retryable: status in [429, 503], next_action: action}, extra)
          )
        )
    end
  rescue
    _ ->
      send_resp(
        conn,
        503,
        Jason.encode!(%{code: "qualification_pending", retryable: true, next_action: "retry"})
      )
  end

  # Keep the landing page independent of vote data, account lookups and report generation.
  def highlights do
    if @public_id in scopes() do
      rows =
        sql(
          """
          WITH open_topics AS (
            SELECT id, state->>'title' AS title, (state->>'created')::bigint AS created,
              state->>'prompt' AS prompt, state->>'closes_at' AS closes_at,
              (SELECT count(DISTINCT r->>'author')
               FROM jsonb_array_elements(state->'replies') r
               WHERE (r->>'created')::bigint BETWEEN $2::bigint - 604800 AND $2
                 AND EXISTS (
                   SELECT 1 FROM jsonb_array_elements(state->'items') i
                   WHERE i->>'id' = r->>'statement_id'
                     AND NOT coalesce((i->>'removed')::boolean,false)
                     AND NOT coalesce((i->>'deleted')::boolean,false)
                 )) AS activity
            FROM consensus_topics
            WHERE board=$1 AND state->>'status'='collecting' AND (state->>'end')::bigint > $2
          )
          (SELECT 'latest',id,title,created,0 AS score,prompt,closes_at FROM open_topics ORDER BY created DESC,id LIMIT 5)
          UNION ALL
          (SELECT 'hot',id,title,created,activity,NULL,NULL FROM open_topics ORDER BY activity DESC,created DESC,id LIMIT 5)
          ORDER BY score DESC,created DESC,id
          """,
          [@public_id, now()]
        )

      latest =
        for ["latest", id, title, _, _, prompt, closes_at] <- rows,
            do: %{id: id, title: title, prompt: prompt, closes_at: closes_at}

      hot = for ["hot", id, title, _, _, _, _] <- rows, do: %{id: id, title: title}
      %{enabled: true, latest: latest, hot: hot}
    else
      %{enabled: false, latest: [], hot: []}
    end
  end

  # The feed needs neither the discussion, article metadata nor individual statements.
  # Apply the same eligibility and suppression checks as the full report before ranking.
  defp featured(b) do
    rows = sql(
      "SELECT state FROM consensus_topics WHERE board=$1 AND state->>'status'='collecting' AND (state->>'end')::bigint > $2",
      [b.hosted_board_id, now()]
    )

    for [t] <- rows do
      data = Map.take(t, ~w(id title prompt created status))

      case t["reports"][hd(@cohorts)] do
        %{"status" => "ready"} ->
          {report, _} = public_report(t, b, hd(@cohorts))
          Map.put(data, "report", Map.take(report, ~w(status cohort participant_count)))

        _ ->
          data
      end
    end
  end

  defp list(b),
    do:
      for(
        [t] <-
          sql(
            "SELECT state FROM consensus_topics WHERE board=$1 ORDER BY state->>'created' DESC",
            [b.hosted_board_id]
          ),
        do: public(t, b, hd(@cohorts))
      )

  defp load(b, id) do
    case sql("SELECT state FROM consensus_topics WHERE board=$1 AND id=$2 FOR UPDATE", [
           b.hosted_board_id,
           id
         ]) do
      [[t]] -> t
      _ -> Repo.rollback({404, "not_found", %{}})
    end
  end

  defp flag(name), do: System.get_env("CONSENSUS_PAUSE_" <> name) == "1"
  defp gate(name), do: require!(!flag(name), 503, "pilot_paused")
  defp policy(b), do: hash({b.posting_policy, minimum(b), rules(b)})
  defp evict(topic), do: sql("DELETE FROM consensus_cache WHERE topic=$1", [topic])

  # Local operator command only. Invalidates the authoritative copy as well as
  # the fast path. Preserve encrypted history to prevent differencing on resume.
  def purge(board) do
    Repo.transaction(fn ->
      for [t] <-
            sql("SELECT state FROM consensus_topics WHERE board=$1 ORDER BY id FOR UPDATE", [
              board
            ]) do
        save(invalidate(t))
        sql("DELETE FROM consensus_snapshots WHERE topic=$1", [t["id"]])
      end

      :ok
    end)
  end

  defp save(t) do
    if t["failure"] || t["review"] || t["invalid"] || t["expired"], do: evict(t["id"])
    sql("UPDATE consensus_topics SET state=$2 WHERE id=$1", [t["id"], t])
    t
  end

  defp dispatch(_, b, [], "GET", _), do: list(b)

  defp dispatch(conn, b, ["editorial", action], "POST", p) do
    require!(System.get_env("CONSENSUS_EDITORIAL_BOARD") == b.hosted_board_id, 404, "not_found")
    {a, _} = auth(conn)

    if b.hosted_board_id != @public_id do
      sql("SELECT hosted_board_id FROM forum_host_boards WHERE hosted_board_id=$1 FOR SHARE", [
        b.hosted_board_id
      ])
    end

    b = board(b.hosted_board_id)
    require!(b, 404, "not_found")
    require!(allowed?(a, b) && moderator?(b, a), 403, "board_restricted")
    require!(is_map(p))

    AnsibleRelay.Consensus.Editorial.call(
      action,
      p,
      b,
      a,
      key("editorial:" <> b.hosted_board_id, a.did),
      fn attrs ->
        publish_topic(conn, b, a, attrs, true)
      end
    )
  end

  defp dispatch(conn, b, [], "POST", p) do
    {a, _} = auth(conn)
    publish_topic(conn, b, a, p, false)
  end

  defp dispatch(conn, b, [id, "report"], "GET", _) do
    cohort = Map.get(conn.query_params, "cohort", hd(@cohorts))
    require!(cohort in @cohorts, 422, "invalid_cohort")
    start = System.monotonic_time()

    result =
      case sql(
             "SELECT reports->$1::text FROM consensus_cache WHERE board=$2 AND topic=$3 AND policy=$4 AND (expires IS NULL OR expires>extract(epoch from clock_timestamp()))",
             [cohort, b.hosted_board_id, id, policy(b)]
           ) do
        [[%{} = report]] -> report
        _ -> public(load(b, id), b, cohort)["report"]
      end

    AnsibleRelay.Metrics.observe(
      "elix_consensus_read_seconds",
      %{},
      (System.monotonic_time() - start) / System.convert_time_unit(1, :second, :native)
    )

    :telemetry.execute(
      [:elix, :consensus, :read],
      %{duration: System.monotonic_time() - start},
      %{cohort: cohort}
    )

    result
  end

  defp dispatch(conn, b, [id | path], method, p) do
    t = load(b, id)
    cohort = Map.get(conn.query_params, "cohort", hd(@cohorts))
    require!(cohort in @cohorts, 422, "invalid_cohort")

    case {method, path} do
      {"GET", []} ->
        public(t, b, cohort)

      {"GET", ["legacy"]} ->
        %{code: "upgrade_required", canonical_url: url(t)}

      {"GET", _} ->
        Repo.rollback({404, "not_found", %{}})

      _ ->
        require!(is_map(p))
        {a, s} = auth(conn)
        k = key(id, a.did)
        context = %{a: a, s: s, b: b, k: k, time: now(), mod: moderator?(b, a)}

        cond do
          method in ["POST", "DELETE"] and path == ["related-threads"] ->
            require!(b.hosted_board_id != @public_id, 404, "not_found")
            if method == "POST", do: gate("CREATE")
            relate(conn, t, b, method, p, a)

          method == "POST" and path == ["exports"] ->
            require!(
              t["export_mode"] == "aggregates_only" and p["kind"] == "aggregates",
              403,
              "export_disabled"
            )

            require!(p["cohort"] in @cohorts, 422, "invalid_cohort")
            public(t, b, p["cohort"])["report"]

          method == "POST" and
              path in [["response-key"], ["responses", "mine"], ["reauth"], ["viewer"]] ->
            private_action(t, path, p, context)

          true ->
            mutate(t, method, path, p, context)
        end
    end
  end

  defp dispatch(_, _, _, _, _), do: Repo.rollback({404, "not_found", %{}})

  defp text(x, max) do
    require!(is_binary(x) and String.length(String.trim(x)) in 1..max)
    String.trim(x)
  end

  defp normalize(x),
    do: x |> String.normalize(:nfc) |> String.trim() |> String.replace(~r/\s+/u, " ")

  defp sign(a, t, doc) do
    document = %{
      "type" => "elix.publication.v1",
      "board" => t["board"],
      "topic" => t["id"],
      "author" => a.did,
      "document" => doc
    }

    {:ok, signature} = HostedCustody.sign_publication(a, document)
    %{"signed_document" => document, "signature" => signature, "public_key" => a.public_key_hex}
  end

  defp entry(t, a, kind, value, source \\ nil) do
    v = %{
      "id" => uuid(),
      "kind" => kind,
      "text" => text(value, 500),
      "source_thread_id" => source,
      "created" => now()
    }

    Map.merge(v, %{"author" => a.did, "proof" => sign(a, t, v)})
  end

  defp publish_topic(conn, b, a, p, editorial) do
    gate("CREATE")
    require!(is_map(p))

    require!(
      allowed?(a, b) && creator?(conn, b, a),
      403,
      "board_restricted"
    )

    intent = text(p["intent_id"], 128)
    creation = if editorial, do: hash({:editorial, a.did, intent}), else: hash({a.did, intent})
    sql("SELECT pg_advisory_xact_lock(hashtext($1))", [creation])

    case sql("SELECT state FROM consensus_topics WHERE board=$1 AND creation=$2", [
           b.hosted_board_id,
           creation
         ]) do
      [[t]] ->
        require!(t["digest"] == hash(p), 409, "intent_reused")
        public(t, b, hd(@cohorts))

      [] ->
        create(a, b, creation, p, editorial)
    end
  end

  defp create(a, b, creation, p, editorial) do
    require!(
      p["mode"] == "consensus_v1" and p["export_mode"] in ~w(aggregates_only no_external_analysis)
    )

    require!(is_list(p["seed_statements"]) and length(p["seed_statements"]) in 3..199)
    require!(is_binary(p["context"]) and String.length(p["context"]) <= 8000)
    require!(is_list(p["source_urls"]) and length(p["source_urls"]) <= 10)

    for link <- p["source_urls"] do
      u = URI.parse(text(link, 2048))

      require!(
        u.scheme == "https" and is_nil(u.userinfo) and is_binary(u.host) and
          Regex.match?(~r/^(?:[a-z0-9-]+\.)+[a-z]{2,}$/i, u.host) and
          not String.ends_with?(u.host, [".local", ".internal", ".localhost"])
      )
    end

    # Optional reviewed article metadata. Keep source_urls as the compatibility
    # and allowlist contract; never fetch a URL or infer a viewpoint here.
    references =
      if Map.has_key?(p, "source_references") do
        refs = p["source_references"]
        require!(is_list(refs) and length(refs) <= 10)

        refs =
          Enum.map(refs, fn ref ->
            require!(is_map(ref) and Enum.all?(Map.keys(ref), &(&1 in ~w(url title publisher viewpoint))))
            url = text(ref["url"], 2048)
            require!(url in p["source_urls"])

            Enum.reduce([{"title", 300}, {"publisher", 120}, {"viewpoint", 1000}], %{"url" => url},
              fn {key, max}, acc ->
                if Map.has_key?(ref, key), do: Map.put(acc, key, text(ref[key], max)), else: acc
              end
            )
          end)

        require!(length(Enum.uniq_by(refs, & &1["url"])) == length(refs))
        %{"source_references" => refs}
      else
        %{}
      end

    origin =
      if Map.has_key?(p, "source_thread_id") do
        id = text(p["source_thread_id"], 128)
        thread = public_thread(b, id)
        require!(thread, 404, "not_found")
        require!(Moderation.authorize_thread_post(id) == :ok, 403, "board_restricted")
        id
      end

    closing =
      case DateTime.from_iso8601(text(p["closes_at"], 40)) do
        {:ok, d, 0} -> DateTime.to_unix(d)
        _ -> 0
      end

    start = now()
    require!(closing > start and closing <= start + @retention)

    meta =
      Map.take(p, ~w(mode context source_urls export_mode))
      |> Map.merge(references)
      |> then(fn m -> if origin, do: Map.put(m, "source_thread_id", origin), else: m end)
      |> Map.merge(%{
        "id" => uuid(),
        "title" => text(p["title"], 160),
        "prompt" => text(p["prompt"], 2000),
        "host" => a.handle,
        "board" => b.hosted_board_id,
        "closes_at" => iso(closing)
      })

    meta = if editorial, do: Map.put(meta, "ai_assisted", true), else: meta

    items = [
      entry(meta, a, "anchor", p["anchor_text"])
      | Enum.map(p["seed_statements"], &entry(meta, a, "ordinary", &1))
    ]

    require!(
      length(Enum.uniq_by(items, &normalize(&1["text"]))) == length(items),
      409,
      "duplicate_statement"
    )

    t =
      Map.merge(meta, %{
        "version" => 1,
        "digest" => hash(p),
        "proof" => sign(a, meta, meta),
        "created" => start,
        "end" => closing,
        "status" => "collecting",
        "items" => items,
        "audit" => [],
        "first" => %{"verified_human" => %{}, "all_accounts" => %{}},
        "armed" => true,
        "quiet" => 0,
        "next_check" => start + 300,
        "next_report" => min(start + 900, closing),
        "members" => %{},
        "intents" => %{},
        "rates" => %{},
        "challenges" => %{},
        "muted" => %{},
        "reports" => %{},
        "cases" => %{},
        "replies" => [],
        "related_threads" => if(origin, do: [relation(a, meta, b, origin, false)], else: [])
      })

    t = Map.put(t, "peer", Stats.run(t, "create")["peer"])

    sql("INSERT INTO consensus_topics (id,board,creation,state) VALUES ($1,$2,$3,$4)", [
      t["id"],
      t["board"],
      creation,
      t
    ])

    public(t, b, hd(@cohorts))
  end

  defp url(%{"board" => @public_id, "id" => id}),
    do: System.get_env("CONSENSUS_PUBLIC_ORIGIN", "https://elix.cool") <> "/deliberations/" <> id

  defp url(t),
    do:
      System.get_env("CONSENSUS_PUBLIC_ORIGIN", "https://elix.cool") <>
        "/boards/" <> t["board"] <> "/deliberations/" <> t["id"]

  def legacy(board_id, id) do
    with b when not is_nil(b) <- board(board_id),
         [[t]] <-
           sql("SELECT state FROM consensus_topics WHERE board=$1 AND id=$2", [
             b.hosted_board_id,
             id
           ]) do
      %{error: "upgrade_required", canonical_url: url(t)}
    else
      _ -> nil
    end
  end

  defp active(t), do: Enum.reject(t["items"], &(&1["removed"] || &1["deleted"]))

  defp witnessed_participants(t) do
    sql(
      "SELECT DISTINCT participant FROM consensus_responses WHERE topic=$1 AND witnessed AND box IS NOT NULL",
      [t["id"]]
    )
    |> MapSet.new(&hd/1)
  end

  defp grants(t, b, check_witnesses \\ true) do
    ids = Map.values(t["members"])

    accounts =
      Repo.all(from(a in HostedAccount, where: a.did in ^ids), log: false)
      |> Map.new(&{&1.did, HostedQualifications.effective(&1)})

    grants =
      Map.new(t["members"], fn {k, did} ->
        a = accounts[did]

        {k,
         %{
           "tier" => if(a, do: a.trust_tier, else: 0),
           "eligible" => !!allowed?(a, b) and !t["muted"][k]
         }}
      end)

    if check_witnesses and !t["expired"] do
      # Only participants who explicitly consented and qualified on a current
      # answer are looked up. Exclude ineligible accounts before calling Issuer.
      candidates =
        t
        |> witnessed_participants()
        |> Enum.filter(&(grants[&1]["eligible"] == true))
        |> Map.new(&{&1, t["members"][&1]})

      case Witness.check(Map.values(candidates)) do
        {:ok, active} ->
          Enum.reduce(candidates, grants, fn {k, did}, acc ->
            put_in(acc, [k, "witnessed"], MapSet.member?(active, did))
          end)

        :error ->
          :witness_unavailable
      end
    else
      grants
    end
  end

  defp valid?(_, :witness_unavailable), do: false

  defp valid?(t, grants) do
    t["expired"] || Enum.all?(t["published_grants"] || %{}, fn {k, g} -> g == grants[k] end)
  end

  defp public_report(t, b, cohort) do
    ok = valid?(t, grants(t, b)) && (is_nil(t["policy"]) || t["policy"] == policy(b))
    report = t["reports"][cohort]

    {status, reason} =
      cond do
        !ok -> {"recomputing", "qualification_pending"}
        t["review"] -> {"under_review", "surge_review"}
        t["failure"] -> {"unavailable", "analysis_key_unavailable"}
        t["invalid"] -> {"recomputing", "snapshot_invalidated"}
        !report -> {"insufficient", "insufficient_n"}
        true -> {nil, nil}
      end

    waiting = %{
      "status" => status,
      "reason_codes" => [reason],
      "mode" => "consensus_v1",
      "cohort" => cohort,
      "participant_count" => nil,
      "as_of" => iso(t["created"]),
      "algorithm_version" => "1.1",
      "items" => []
    }

    responses = if status, do: waiting, else: report
    last_safe = if status == "under_review" && ok && !t["invalid"], do: report
    {responses, last_safe}
  end

  defp public(t, b, cohort) do
    {responses, last_safe} = public_report(t, b, cohort)
    visible = MapSet.new(active(t), & &1["id"])

    replies =
      t["replies"]
      |> Enum.filter(&MapSet.member?(visible, &1["statement_id"]))
      |> Enum.sort_by(&{-&1["created"], &1["id"]})
      |> Enum.map(fn r ->
        g = HostedQualifications.current(r["author"])

        Map.take(r, ~w(id text created statement_id handle))
        |> Map.put("verified", !!(g && g.trust_tier == 2))
      end)

    Map.take(t, @public)
    |> Map.merge(%{
      "canonical_url" => url(t),
      "board_title" => b.title,
      "scope" => scope(b),
      "related_threads" => public_related(t),
      "min_post_tier" => minimum(b),
      "witness_available" => Witness.enabled?(),
      "report" => responses,
      "locked" => !!t["locked"],
      "rules" => rules(b),
      "last_safe" => last_safe,
      "replies" => replies,
      "status" =>
        if(now() >= t["end"] && t["status"] == "collecting", do: "frozen", else: t["status"]),
      "statements" =>
        Enum.map(active(t), fn item ->
          view = Map.take(item, ~w(id text kind source_thread_id created))
          if view["source_thread_id"] && !public_thread(b, view["source_thread_id"]),
            do: Map.put(view, "source_thread_id", nil),
            else: view
        end)
    })
  end

  defp rows(t, k),
    do:
      for(
        [sid, v, tier, box, witnessed] <-
          sql(
            "SELECT sid,version,tier,box,witnessed FROM consensus_responses WHERE topic=$1 AND participant=$2",
            [t["id"], k]
          ),
        do: %{
          "sid" => sid,
          "version" => v,
          "tier" => tier,
          "box" => box,
          "witnessed" => witnessed
        }
      )

  defp input(t, b, g) do
    votes =
      sql(
        "SELECT participant,sid,version,tier,box,witnessed FROM consensus_responses WHERE topic=$1 AND box IS NOT NULL",
        [t["id"]]
      )
      |> Enum.group_by(&hd/1, fn [_, sid, v, tier, box, witnessed] ->
        %{sid: sid, version: v, tier: tier, box: box, witnessed: witnessed}
      end)

    require!(Enum.all?(votes, fn {k, _} -> g[k] != nil end), 503, "qualification_pending")

    %{
      people: Enum.map(votes, fn {k, rs} -> Map.merge(g[k], %{key: k, rows: rs}) end),
      statements: Enum.map(active(t), &%{id: &1["id"], kind: &1["kind"], accepted: true}),
      policy: Map.take(b.posting_policy, ~w(min_group_size min_report_participants))
    }
  end

  defp private_action(t, ["viewer"], _, c) do
    me = rows(t, c.k)
    current = Enum.filter(me, & &1["box"])
    answered = Enum.map(current, & &1["sid"])
    pool = active(t)

    assignment =
      if t["status"] == "collecting" && now() < t["end"] do
        data = input(t, c.b, grants(t, c.b, false))

        Stats.run(
          t,
          "queue",
          Map.merge(data, %{
            answered: answered,
            order: Map.new(pool, &{&1["id"], hash({c.k, &1["id"]})}),
            authors: Map.new(pool, &{&1["id"], key(t["id"], &1["author"])})
          })
        )
      else
        %{"queue" => []}
      end

    %{
      moderator: c.mod,
      can_post: allowed?(c.a, c.b) && !t["muted"][c.k],
      queue: assignment["queue"],
      # Stable for this participant and topic without exposing the participant key.
      anchor_slot: :erlang.phash2({:anchor, c.k}, min(3, length(assignment["queue"]) + 1)),
      queue_unavailable: !!assignment["unavailable"],
      hidden:
        for(
          i <- t["items"],
          i["removed"] && (i["author"] == c.a.did || c.mod),
          do: Map.take(i, ~w(id text duplicate_of))
        ),
      versions: Map.new(me, &{&1["sid"], &1["version"]}),
      answered: answered,
      reconfirm: for(r <- current, r["tier"] != 2 and c.a.trust_tier == 2, do: r["sid"]),
      own: for(i <- t["items"], i["author"] == c.a.did, do: i["id"]),
      cases:
        for(
          {id, r} <- t["cases"],
          c.mod || r["by"] == c.k,
          do: Map.take(r, ~w(target_id reason_code status action)) |> Map.put("id", id)
        )
    }
  end

  defp private_action(t, ["response-key"], _, c) do
    postable(t, c)
    %{key_id: 1, peer: t["peer"], participant_key: c.k, expires_at: iso(c.time + 300)}
  end

  defp private_action(t, ["reauth"], p, c) do
    require!(c.time < t["end"] + @retention, 409, "deliberation_closed")
    require!(is_binary(p["receiver"]) and byte_size(p["receiver"]) == 44)
    nonce = uuid()

    challenge = %{
      "nonce" => nonce,
      "receiver" => p["receiver"],
      "session" => hash(c.s.token_hash),
      "time" => System.system_time(:microsecond)
    }

    put_in(t, ["challenges", c.k], challenge) |> save()
    %{nonce: nonce}
  end

  defp private_action(t, ["responses", "mine"], p, c) do
    require!(c.time < t["end"] + @retention, 409, "deliberation_closed")
    challenge = t["challenges"][c.k]

    require!(
      p["reauth_proof"] == "new_session" && challenge &&
        challenge["session"] != hash(c.s.token_hash) &&
        DateTime.to_unix(c.s.inserted_at, :microsecond) >= challenge["time"] &&
        System.system_time(:microsecond) - challenge["time"] < 120_000_000 &&
        challenge["nonce"] == p["nonce"] && challenge["receiver"] == p["receiver"],
      403,
      "reauth_required"
    )

    me = Enum.filter(rows(t, c.k), & &1["box"])

    data =
      Stats.run(t, "mine", %{
        people: [%{key: c.k, tier: c.a.trust_tier, rows: me}],
        receiver: challenge["receiver"],
        nonce: challenge["nonce"]
      })

    update_in(t["challenges"], &Map.delete(&1, c.k)) |> save()

    %{
      responses:
        Enum.map(data["responses"], &Map.put(&1, "withdraw_until", iso(t["end"] + @retention)))
    }
  end

  defp postable(t, c) do
    gate("RESPONSES")
    require!(t["status"] == "collecting" and c.time < t["end"], 409, "deliberation_closed")
    require!(c.a.trust_tier >= minimum(c.b), 403, "tier_required")
    require!(allowed?(c.a, c.b) && !t["muted"][c.k], 403, "board_restricted")
  end

  defp rate(t, c, type) do
    postable(t, c)

    {span, limits} =
      case type do
        "vote" -> {60, [12, 24, 40]}
        "reply" -> {86400, [10, 30, 60]}
        "statement" -> {86400, [3, 6, 10]}
      end

    max_n = Enum.at(limits, c.a.trust_tier)
    board_limit = get_in(c.b.posting_policy, ["consensus_limits", type]) || max_n
    bucket = c.k <> type
    recent = Enum.filter(t["rates"][bucket] || [], &(&1 > c.time - span))

    require!(length(recent) < min(board_limit, max_n), 429, "rate_limited", %{
      retry_after: (List.last(recent) || c.time) + span - c.time
    })

    put_in(t, ["rates", bucket], [c.time | recent])
  end

  defp mutate(t, method, path, p, c) do
    intent = text(p["intent_id"], 128)
    id = hash({c.k, intent})
    digest = hash({method, path, p})

    case t["intents"][id] do
      nil ->
        {new, extra} = change(t, method, path, p, c)

        result =
          Map.merge(%{"receipt" => uuid(), "version" => new["version"], "pending" => true}, extra)

        new |> put_in(["intents", id], %{"digest" => digest, "result" => result}) |> save()
        result

      %{"digest" => ^digest, "result" => r} ->
        r

      _ ->
        Repo.rollback({409, "intent_reused", %{}})
    end
  end

  defp bump(t), do: update_in(t["version"], &(&1 + 1))

  defp invalidate(t),
    do: Map.merge(t, %{"reports" => %{}, "invalid" => true, "next_report" => now()})

  defp item(t, sid) do
    i = Enum.find(t["items"], &(&1["id"] == sid && !&1["deleted"]))
    require!(i, 404, "not_found")
    i
  end

  defp change(t, method, ["statements", sid, "vote"], p, c) when method in ["PUT", "DELETE"] do
    require!(c.time < t["end"] + @retention, 409, "deliberation_closed")
    i = item(t, sid)
    old = Enum.find(rows(t, c.k), &(&1["sid"] == sid))
    version = old["version"] || 0
    require!(version == p["supersedes"], 409, "stale_vote_intent", %{current_version: version})

    {t, witnessed} =
      if method == "PUT" do
        t = rate(t, c, "vote")
        require!(!i["removed"] && p["consent"] == true, 403, "board_restricted")
        box = p["box"]

        require!(
          p["mode"] == "consensus_v1" and p["key_id"] == 1 and is_map(box) and map_size(box) == 3 and
            Map.keys(p) -- ~w(mode box key_id intent_id supersedes consent witness_consent) == [] and
            is_boolean(Map.get(p, "witness_consent", false)) and
            Enum.all?([{"epk", 44}, {"iv", 16}, {"ciphertext", 24}], fn {k, n} ->
              is_binary(box[k]) and byte_size(box[k]) == n
            end),
          422,
          "encrypted_response_required"
        )

        Stats.run(t, "validate", %{
          people: [%{key: c.k, rows: [%{sid: sid, version: version + 1, box: box}]}]
        })

        witnessed =
          if p["witness_consent"] == true do
            case Witness.check([c.a.did]) do
              {:ok, active} -> MapSet.member?(active, c.a.did)
              :error -> Repo.rollback({503, "qualification_pending", %{}})
            end
          else
            false
          end

        require!(now() < t["end"], 409, "deliberation_closed")

        require!(
          HostedQualifications.effective(c.a).trust_tier == c.a.trust_tier &&
            allowed?(HostedQualifications.effective(c.a), c.b),
          403,
          "board_restricted"
        )

        t = put_in(t, ["members", c.k], c.a.did)

        t =
          if i["kind"] == "ordinary" do
            cohorts = if c.a.trust_tier == 2, do: @cohorts, else: ["all_accounts"]

            Enum.reduce(cohorts, t, fn name, acc ->
              update_in(acc, ["first", name], &Map.put_new(&1, c.k, c.time))
            end)
          else
            t
          end

        {t, witnessed}
      else
        require!(old && old["box"], 404, "not_found")
        {invalidate(t), false}
      end

    write = method == "PUT"
    if witnessed or (old && old["witnessed"]), do: evict(t["id"])

    sql(
      "INSERT INTO consensus_responses(topic,participant,sid,version,tier,box,witnessed) VALUES($1,$2,$3,$4,$5,$6,$7) ON CONFLICT(topic,participant,sid) DO UPDATE SET version=excluded.version,tier=excluded.tier,box=excluded.box,witnessed=excluded.witnessed",
      [
        t["id"],
        c.k,
        sid,
        version + 1,
        if(write, do: c.a.trust_tier),
        if(write, do: p["box"]),
        witnessed
      ]
    )

    {t, %{"version" => version + 1}}
  end

  defp change(t, "POST", ["statements"], p, c) do
    require!(length(t["items"]) < 200, 409, "statement_limit")
    t = rate(t, c, "statement")
    value = normalize(text(p["text"], 500))
    existing = Enum.find(t["items"], &(!&1["deleted"] && normalize(&1["text"]) == value))
    require!(!existing, 409, "duplicate_statement", %{statement_id: existing["id"]})

    if ref = p["source_thread_id"] do
      require!(is_binary(ref))
      require!(public_thread(c.b, ref))
    end

    i = entry(t, c.a, "ordinary", value, p["source_thread_id"])
    {update_in(t["items"], &(&1 ++ [i])) |> bump(), %{"id" => i["id"]}}
  end

  defp change(t, "POST", ["replies"], p, c) do
    t = rate(t, c, "reply")
    i = item(t, p["statement_id"])
    require!(!i["removed"] && !t["locked"], 403, "board_restricted")

    v = %{
      "statement_id" => i["id"],
      "id" => uuid(),
      "text" => text(p["text"], 2000),
      "created" => c.time,
      "handle" => c.a.handle
    }

    reply = Map.merge(v, %{"author" => c.a.did, "proof" => sign(c.a, t, v)})
    {update_in(t["replies"], &[reply | &1]), %{"id" => v["id"]}}
  end

  defp change(t, "DELETE", ["statements", sid], p, c) do
    i = item(t, sid)
    require!(i["author"] == c.a.did, 403, "board_restricted")
    check_version(t, p)
    tomb = %{"id" => sid, "deleted" => true, "at" => c.time}
    deleted = Map.put(tomb, "proof", sign(c.a, t, tomb))
    sql("DELETE FROM consensus_responses WHERE topic=$1 AND sid=$2", [t["id"], sid])
    t = update_in(t["items"], &Enum.map(&1, fn r -> if r["id"] == sid, do: deleted, else: r end))

    t =
      if i["kind"] == "anchor" and t["status"] == "collecting",
        do: Map.put(t, "status", "frozen"),
        else: t

    if t["expired"] do
      reports =
        Map.new(t["reports"], fn {name, r} ->
          remaining = Enum.reject(r["items"], &(&1["statement_id"] == sid))

          safe =
            if i["kind"] == "anchor" || !Enum.any?(remaining, & &1["classification"]),
              do:
                Map.merge(r, %{
                  "status" => "insufficient",
                  "participant_count" => nil,
                  "items" => []
                }),
              else: Map.put(r, "items", remaining)

          {name, safe}
        end)

      {Map.put(t, "reports", reports) |> bump(), %{}}
    else
      {t |> bump() |> invalidate(), %{}}
    end
  end

  defp change(t, "POST", ["moderation"], p, c) do
    action = p["action"]
    target = p["target_id"]
    reason = text(p["reason_code"], 80)

    require!(
      reason in ~w(duplicate spam harassment off_topic appeal policy review completed mistake)
    )

    check_version(t, p)
    id = uuid()

    event = %{
      "id" => id,
      "at" => c.time,
      "target_id" => target,
      "action" => action,
      "reason_code" => reason,
      "rule" => "board_discussion"
    }

    if action in ~w(report appeal) do
      i = item(t, target)

      if action == "appeal" do
        require!(i["author"] == c.a.did && !!t["decisions"][target], 403, "board_restricted")
      end

      require!(
        !Enum.any?(t["cases"], fn {_, r} ->
          r["by"] == c.k && r["target_id"] == target && r["status"] == "open"
        end),
        409,
        "already_reported"
      )

      r = Map.merge(event, %{"by" => c.k, "status" => "open"})
      {put_in(t, ["cases", id], r), %{"id" => id}}
    else
      require!(c.mod && allowed?(c.a, c.b) && !t["muted"][c.k], 403, "board_restricted")
      r = t["cases"][p["case_id"]]

      if p["case_id"],
        do: require!(r && r["status"] == "open" && r["target_id"] == target, 409, "stale_version")

      appeals =
        Enum.any?(t["cases"], fn {_, x} ->
          x["status"] == "open" && x["target_id"] == target && x["action"] == "appeal"
        end)

      if appeals,
        do:
          require!(
            r && r["action"] == "appeal" && t["decisions"][target] != c.k,
            403,
            "independent_review_required"
          )

      t =
        cond do
          action in ~w(freeze publish archive review_release lock unlock) ->
            require!(target == t["id"])

            case action do
              "lock" ->
                require!(!t["locked"], 409, "stale_version")
                Map.put(t, "locked", true)

              "unlock" ->
                require!(t["locked"], 409, "stale_version")
                Map.put(t, "locked", false)

              "freeze" ->
                require!(t["status"] == "collecting", 409, "stale_version")
                Map.merge(t, %{"status" => "frozen", "next_report" => c.time})

              "publish" ->
                gate("PUBLISH")

                require!(
                  t["status"] == "frozen" && !t["review"] && !t["invalid"] && !t["failure"] &&
                    t["next_report"] > c.time && map_size(t["reports"]) > 0 &&
                    valid?(t, grants(t, c.b)),
                  409,
                  "not_settled"
                )

                Map.put(t, "status", "published")

              "archive" ->
                require!(t["status"] == "published", 409, "stale_version")
                Map.put(t, "status", "archived")

              "review_release" ->
                require!(t["review"], 409, "stale_version")

                Map.merge(t, %{
                  "review" => nil,
                  "armed" => false,
                  "quiet" => 0,
                  "next_report" => c.time
                })
            end

          action in ~w(reject_duplicate remove restore mute unmute uphold dismiss) ->
            i = item(t, target)

            if action == "reject_duplicate" do
              original = item(t, p["original_id"])

              require!(
                original["id"] != target && !original["removed"] && original["kind"] == "ordinary"
              )
            end

            require!(i["kind"] == "ordinary" || action in ~w(dismiss uphold))

            t =
              cond do
                action in ~w(mute unmute) ->
                  put_in(t, ["muted", key(t["id"], i["author"])], action == "mute")

                action in ~w(uphold dismiss) ->
                  require!(r)
                  t

                true ->
                  require!(action == "restore" == !!i["removed"], 409, "stale_version")

                  updated =
                    Map.merge(i, %{
                      "removed" => action != "restore",
                      "duplicate_of" => if(action == "reject_duplicate", do: p["original_id"])
                    })

                  update_in(
                    t["items"],
                    &Enum.map(&1, fn x -> if x == i, do: updated, else: x end)
                  )
              end

            t |> Map.put("decisions", Map.put(t["decisions"] || %{}, target, c.k)) |> invalidate()

          true ->
            Repo.rollback({422, "invalid_action", %{}})
        end

      t = if r, do: put_in(t, ["cases", p["case_id"], "status"], "resolved"), else: t

      event =
        if action == "reject_duplicate",
          do: Map.put(event, "original_id", p["original_id"]),
          else: event

      {update_in(t["audit"], &[event | &1]) |> bump(), %{}}
    end
  end

  defp change(_, _, _, _, _), do: Repo.rollback({404, "not_found", %{}})

  defp check_version(t, p),
    do:
      require!(t["version"] == p["expected_version"], 409, "stale_version", %{
        current_version: t["version"]
      })

  def tick(time \\ now()) do
    # Retention remains binding after opt-out or a change in board visibility.
    enabled = scopes()

    for [id, topic] <-
          sql(
            "SELECT board,id FROM consensus_topics WHERE state->>'expired' IS NULL AND (board=ANY($1::text[]) OR (state->>'end')::bigint <= $2)",
            [enabled, time - @retention]
          ) do
      b = board(id)

      result =
        Repo.transaction(
          fn ->
            [[original]] =
              sql("SELECT state FROM consensus_topics WHERE board=$1 AND id=$2", [id, topic])

            require!(
              !original["expired"] && (b != nil || time >= original["end"] + @retention),
              409,
              "inactive"
            )

            t = original

            t =
              if t["status"] == "collecting" && time >= t["end"],
                do: Map.merge(t, %{"status" => "frozen", "next_report" => time}) |> bump(),
                else: t

            t =
              if time >= t["next_check"] do
                Clock.review(t, time) |> Map.put("next_check", time + 300)
              else
                t
              end

            next =
              cond do
                time >= t["end"] + @retention ->
                  unchanged!(original)
                  t = if b && valid?(t, grants(t, b)), do: t, else: Map.put(t, "reports", %{})
                  Stats.run(t, "destroy")
                  sql("DELETE FROM consensus_responses WHERE topic=$1", [topic])

                  Map.merge(t, %{
                    "intents" => %{},
                    "expired" => true,
                    "failure" => false,
                    "invalid" => false,
                    "review" => nil,
                    "members" => %{},
                    "first" => %{},
                    "history" => nil,
                    "challenges" => %{},
                    "rates" => %{},
                    "published_grants" => %{}
                  })

                t["review"] || flag("PUBLISH") ->
                  t

                time >= t["next_report"] ->
                  :prepare

                true ->
                  t
              end

            if next == :prepare do
              # Commit the clock transition before starting expensive crypto.
              # No transaction or pool connection is held while the sidecar works.
              current = t

              if current != original do
                unchanged!(original)
                save(current)
              end

              {:prepare, current}
            else
              if next != original do
                unchanged!(original)
                save(next)
              end

              :done
            end
          end,
          timeout: 60_000
        )

      result =
        case result do
          {:ok, {:prepare, current}} -> recompute(current, b, time)
          other -> other
        end

      if match?({:error, {503, _, _}}, result),
        do: AnsibleRelay.Metrics.inc("elix_consensus_failures_total")

      if match?({:error, {503, _, _}}, result) && b != nil do
        Repo.transaction(fn ->
          t = load(b, topic)
          if time >= t["next_report"], do: save(Map.put(t, "failure", true))
        end)
      end
    end
  end

  defp unchanged!(original) do
    locked = load(%{hosted_board_id: original["board"]}, original["id"])
    require!(locked == original, 409, "superseded")
  end

  defp recompute(t, b, time) do
    started = System.monotonic_time()
    g = grants(t, b)

    with {:ok, data} <-
           Repo.transaction(
             fn ->
               require!(is_map(g), 503, "qualification_pending")
               inputs = input(t, b, g)
               unchanged!(t)
               Map.merge(inputs, %{as_of: iso(time), history: t["history"]})
             end,
             timeout: 60_000
           ),
         {:ok, response} <- Stats.publish(t, data) do
      :telemetry.execute([:elix, :consensus, :before_commit], %{count: 1}, %{})

      Repo.transaction(
        fn ->
          unchanged!(t)
          snapshot(t, b, time, g, response, started) |> save()
        end,
        timeout: 60_000
      )
    else
      :error -> {:error, {503, "analysis_key_unavailable", %{}}}
      err -> err
    end
  end

  defp snapshot(t, b, time, g, response, started) do
    require!(
      is_map(response["history"]) and is_map(response["reports"]) and
        Enum.all?(@cohorts, &is_map(response["reports"][&1])),
      503,
      "analysis_key_unavailable"
    )

    gate("PUBLISH")
    ids = Map.values(t["members"])
    # Close the race between the last qualification check and trigger installation.
    grants =
      sql("SELECT verification_grants FROM hosted_accounts WHERE did=ANY($1) FOR SHARE", [ids])

    expires =
      for [sources] <- grants,
          {_, grant} <- sources,
          entry <- [grant | Map.values(grant["attributes"] || %{})],
          entry["status"] == "active",
          is_binary(entry["expires_at"]),
          {:ok, date, _} <- [DateTime.from_iso8601(entry["expires_at"])],
          DateTime.to_unix(date) >= now(),
          do: DateTime.to_unix(date)

    require!(
      g == grants(t, b) && policy(board(t["board"])) == policy(b),
      503,
      "qualification_pending"
    )

    revision = (t["revision"] || 0) + 1

    hold =
      response["pending"] && !t["invalid"] && valid?(t, g) && t["policy"] == policy(b) &&
        Enum.any?(t["reports"], fn {cohort, r} ->
          Enum.any?(r["items"], fn old ->
            old["classification"] &&
              Enum.any?(
                response["reports"][cohort]["items"],
                &(&1["statement_id"] == old["statement_id"] && is_nil(&1["classification"]))
              )
          end)
        end)

    reports =
      if hold,
        do:
          Map.new(t["reports"], fn {k, r} ->
            {k, Map.put(r, "reason_codes", ["pending_changes"])}
          end),
        else: response["reports"]

    for {name, report} <- reports,
        do:
          sql(
            "INSERT INTO consensus_snapshots(topic,cohort,revision,report) VALUES($1,$2,$3,$4)",
            [t["id"], name, revision, report]
          )

    evict(t["id"])

    # Witness withdrawal is independent of account updates. These reports
    # must use the live qualification path, never the tier-only fast cache.
    if MapSet.size(witnessed_participants(t)) == 0 do
      sql(
        "INSERT INTO consensus_cache(topic,board,policy,watch,expires,reports) VALUES ($1,$2,$3,$4,$5,$6)",
        [t["id"], t["board"], policy(b), ids, Enum.min(expires, fn -> nil end), reports]
      )
    end

    AnsibleRelay.Metrics.set(
      "elix_consensus_snapshot_seconds",
      %{},
      (System.monotonic_time() - started) / System.convert_time_unit(1, :second, :native)
    )

    :telemetry.execute(
      [:elix, :consensus, :snapshot],
      %{duration: System.monotonic_time() - started},
      %{held: hold == true}
    )

    Map.merge(t, %{
      "policy" => policy(b),
      "revision" => revision,
      "reports" => reports,
      "failure" => false,
      "invalid" => false,
      "next_report" => time + 900,
      "history" => response["history"],
      "published_grants" => g
    })
  end
end
