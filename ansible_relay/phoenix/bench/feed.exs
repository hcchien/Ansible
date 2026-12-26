# Run via FEED_LOAD=1 FEED_SCENARIO=legacy python3 scripts/release/v3_isolated.py
# Use FEED_SCENARIO=native for the V3 control.
defmodule FeedLoad do
  alias AnsibleRelay.{Repo, HostedCustody, BoardSubscriptions, ForumHost.Store}
  @readers 100
  @seconds 30

  def run do
    :test = Mix.env()
    "isolated" = System.fetch_env!("FEED_LOAD")
    config = Application.fetch_env!(:ansible_relay, Repo)
    "127.0.0.1" = config[:hostname]
    "review_v3" = config[:database]
    [ip: {127, 0, 0, 1}] = Application.fetch_env!(:ansible_relay, :listen_options)

    Application.put_env(
      :ansible_relay,
      Repo,
      config |> Keyword.delete(:pool) |> Keyword.merge(pool_size: 10, log: false)
    )

    Logger.configure(level: :warning)
    {:ok, _} = Application.ensure_all_started(:ansible_relay)
    {:ok, _} = Finch.start_link(name: BenchClient, pools: %{default: [size: 64]})
    url = "http://127.0.0.1:#{Application.fetch_env!(:ansible_relay, :port)}"
    scenario = System.fetch_env!("FEED_SCENARIO")
    true = scenario in ~w(native legacy)
    legacy = scenario == "legacy"
    readers = seed(legacy)
    IO.puts("FEED scenario=#{if legacy, do: "legacy", else: "native"}")
    :ets.new(:samples, [:named_table, :public, :duplicate_bag, write_concurrency: true])

    :ok =
      :telemetry.attach(:feed_bench, [:ansible_relay, :feed, :stop], &__MODULE__.sample/4, nil)

    for i <- 0..(@readers - 1), do: pair(url, elem(readers, i))
    for rate <- [100, 500], do: phase(rate, url, readers)

    %{rows: [[scans, tuples]]} =
      Repo.query!(
        "SELECT seq_scan,seq_tup_read FROM pg_stat_user_tables WHERE relname='hosted_contents'"
      )

    IO.puts("FEED hosted_contents cumulative seq_scans=#{scans} seq_rows=#{tuples}")
  end

  def sample(_, m, %{endpoint: key}, _) do
    :ets.insert(:samples, {key, m.sql, m.writes, m.queue, m.db})
  end

  defp signed(did, key, type, id, payload) do
    op = %{
      op_id: "op-" <> id,
      author_did: did,
      entity_type: type,
      entity_id: id,
      op_type: "insert",
      payload: Base.encode64(Jason.encode!(payload)),
      received_at: "2026-09-14T00:00:00Z"
    }

    sig =
      :crypto.sign(:eddsa, :none, HostedCustody.canonical_op_signing_payload(op), [key, :ed25519])

    {:ok, _} =
      AnsibleRelay.OpStore.append(Map.put(op, :signature, Base.encode16(sig, case: :lower)))
  end

  defp history(i, board) do
    did = "did:key:load-#{i}"
    {pub, key} = :crypto.generate_key(:eddsa, :ed25519)
    AnsibleRelay.IdentityCache.put(did, Base.encode16(pub, case: :lower), "fixture-#{i}")

    for j <- 1..10 do
      type = if j == 10, do: "thread", else: "note"
      root = "#{type}-#{i}-#{j}"
      payload = %{"visibility" => "public", "body" => String.duplicate("x", 160)}
      payload = if j == 10, do: Map.put(payload, "boardId", board), else: payload
      signed(did, key, type, root, payload)

      signed(did, key, "comment", "comment-#{i}-#{j}", %{
        "threadId" => root,
        "targetId" => root,
        "body" => "reply"
      })
    end

    did
  end

  defp seed(legacy) do
    # Background roots and interactions ensure index selection matters.
    Repo.query!("""
    INSERT INTO hosted_contents (publication_id,entity_type,entity_id,author_did,payload,
      signed_document,signature,signature_format,public_key_hex,created_at,inserted_at,updated_at)
    SELECT 'old-'||i, CASE WHEN i%2=0 THEN 'note' ELSE 'comment' END, 'old-'||i,
      'did:test:bg'||(i%1000), jsonb_build_object('targetId','old-'||(i-1)),
      '{}','synthetic','native','00',now(),now(),now() FROM generate_series(1,100000) i
    """)

    readers =
      for i <- 1..@readers do
        {:ok, a} =
          HostedCustody.register(%{
            handle: "load_#{i}",
            auth_method: "email",
            auth_subject: "load#{i}@example.test"
          })

        {:ok, s} = HostedCustody.create_session(a, "ios", "test")

        {:ok, b} =
          Store.create_board(%{
            intent_id: Ecto.UUID.generate(),
            author_did: a.did,
            title: "Load #{i}",
            description: "",
            tags: [],
            posting_policy: %{"min_post_tier" => 0}
          })

        {:ok, _} = BoardSubscriptions.set(a.id, b.hosted_board_id, true)

        Repo.query!(
          "INSERT INTO read_follow_edges(follower_did,author_did,created_at) SELECT $1,'did:test:public-'||$2::text||'-'||j,now() FROM generate_series(1,100) j",
          [a.did, to_string(i)]
        )

        author = if legacy, do: history(i, b.hosted_board_id), else: "did:test:private-#{i}"

        Repo.insert_all("private_author_subscriptions", [
          %{account_id: Ecto.UUID.dump!(a.id), author_did: author}
        ])

        Repo.query!(
          """
          INSERT INTO hosted_contents (publication_id,entity_type,entity_id,author_did,board_id,thread_id,payload,
            signed_document,signature,signature_format,public_key_hex,created_at,inserted_at,updated_at)
          SELECT k||id,k,k||id,
            CASE WHEN k='reaction' THEN $1::text WHEN j=1 THEN 'did:test:public-'||$2::text||'-1'
              WHEN j=10 THEN 'did:test:board' ELSE 'did:test:private-'||$2 END,
            CASE WHEN j=10 THEN $3::text END, CASE WHEN k='comment' THEN root END,
            CASE WHEN k='reaction' THEN jsonb_build_object('targetId',root,'targetType',t,'reactionType','happy')
              ELSE jsonb_build_object('content',repeat('x',160)) END,
            jsonb_build_object('sample',repeat('y',320)),repeat('s',96),'native',repeat('0',64),now(),now(),now()
          FROM generate_series(1,10) j
          CROSS JOIN LATERAL (SELECT '-'||$2::text||'-'||j AS id, CASE WHEN j=10 THEN 'thread' ELSE 'note' END AS t) f
          CROSS JOIN LATERAL (SELECT t||id AS root,unnest(ARRAY[t,'comment','reaction']) AS k) r
          WHERE NOT $4::boolean OR k='reaction'
          """,
          [a.did, to_string(i), b.hosted_board_id, legacy]
        )

        {s.token, a.did,
         if(legacy, do: "legacy_derived_payload", else: "signed_current_publication"),
         MapSet.new(for j <- 1..10, do: "#{if j == 10, do: "thread", else: "note"}-#{i}-#{j}")}
      end

    if legacy do
      {:ok, dry} = AnsibleRelay.LegacyContentMigration.run()

      {:ok, %{inserted: 2000}} =
        AnsibleRelay.LegacyContentMigration.run(
          apply: true,
          expected_fingerprint: dry.fingerprint
        )
    end

    Repo.query!("ANALYZE")
    List.to_tuple(readers)
  end

  defp now, do: System.monotonic_time(:microsecond)

  defp request(method, path, headers, body) do
    {:ok, %{status: 200, body: data}} =
      Finch.build(method, path, headers, body) |> Finch.request(BenchClient)

    Jason.decode!(data)["items"]
  end

  defp pair(url, {token, did, provenance, expected}) do
    start = now()

    rows =
      request(
        :get,
        url <> "/api/v3/home?limit=10&include_engagement=false",
        [{"authorization", "Bearer " <> token}],
        nil
      )

    mid = now()
    10 = length(rows)
    ^expected = MapSet.new(rows, & &1["entity_id"])
    true = Enum.all?(rows, &(&1["content_provenance"] == provenance))

    body =
      Jason.encode!(%{
        viewer: did,
        targets: Enum.map(rows, &Map.take(&1, ["entity_id", "entity_type"]))
      })

    stats =
      request(:post, url <> "/api/v1/engagement", [{"content-type", "application/json"}], body)

    stop = now()
    10 = length(stats)
    ^expected = MapSet.new(stats, & &1["entity_id"])

    true =
      Enum.all?(
        stats,
        &(&1["comment_count"] == 1 and &1["reaction_count"] == 1 and
            &1["my_reaction"]["authorDid"] == did)
      )

    {mid - start, stop - mid, stop - start}
  end

  defp p95(xs), do: xs |> Enum.sort() |> Enum.at(ceil(length(xs) * 0.95) - 1) |> Kernel./(1000)

  defp phase(rate, url, readers) do
    :ets.delete_all_objects(:samples)
    # Allow 1% scheduling headroom but gate on completed throughput.
    offered = div(rate * 101, 100)
    n = offered * @seconds
    start = now()

    jobs =
      for i <- 0..(n - 1) do
        due = start + div(i * 1_000_000, offered)
        Process.sleep(max(0, div(due - now(), 1000)))

        Task.async(fn ->
          try do
            {h, e, _} = pair(url, elem(readers, rem(i, @readers)))
            {h, e, now() - due}
          rescue
            _ -> :error
          catch
            :exit, _ -> :error
          end
        end)
      end

    results = Task.await_many(jobs, 60_000)
    actual = Float.round(n * 1_000_000 / (now() - start), 2)
    ok = Enum.reject(results, &(&1 == :error))
    errors = n - length(ok)
    [home, eng, total] = for j <- 0..2, do: p95(Enum.map(ok, &elem(&1, j)))
    samples = :ets.tab2list(:samples)

    [h, e] =
      for key <- [:home, :engagement], do: Enum.max(for {^key, q, _, _, _} <- samples, do: q)

    writes = Enum.sum(for {_, _, w, _, _} <- samples, do: w)

    [queue, db] =
      for j <- [3, 4],
          do:
            p95(Enum.map(samples, &System.convert_time_unit(elem(&1, j), :native, :microsecond)))

    IO.puts(
      "FEED rate=#{rate} pairs=#{n} actual_pairs_s=#{actual} errors=#{errors} p95_ms home=#{home} engagement=#{eng} pair=#{total} queue=#{queue} db=#{db} max_sql=#{h}+#{e} writes=#{writes}"
    )

    true = actual >= rate and errors / n < 0.001 and length(samples) >= 2 * length(ok)
    true = h + e <= 5 and h > 0 and e > 0 and writes == 0
    true = rate != 100 or max(max(home, eng), total) < 200
  end
end

FeedLoad.run()
