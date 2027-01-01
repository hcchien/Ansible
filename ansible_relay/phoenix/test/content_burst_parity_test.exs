defmodule AnsibleRelay.ContentBurstParityCases do
  @moduledoc false

  defmacro __using__(opts) do
    backend = Keyword.fetch!(opts, :backend)

    quote do
      use ExUnit.Case, async: false
      import Plug.Test
      import Plug.Conn, only: [put_req_header: 3, get_resp_header: 2]

      alias AnsibleRelay.{AbuseDetector, HostedCustody, HostedQualifications, Metrics, Repo}
      alias AnsibleRelay.ForumHost.Store
      alias AnsibleRelay.Web.Router
      @opts Router.init([])
      @backend unquote(backend)

      if @backend == :redis, do: @moduletag(:redis)

      setup do
        :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
        Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})

        previous =
          for key <- [
                :abuse_limiter_adapter,
                :abuse_detector_clock,
                :content_rate_limits,
                :content_window_limits
              ],
              into: %{},
              do: {key, Application.fetch_env(:ansible_relay, key)}

        conn =
          if @backend == :redis do
            url =
              System.get_env("REDIS_TEST_URL") ||
                flunk("REDIS_TEST_URL is required for :redis tests")

            {:ok, pid} = Redix.start_link(url, name: :relay_redis)
            Process.unlink(pid)
            pid
          end

        on_exit(fn ->
          Enum.each(previous, fn
            {key, {:ok, value}} -> Application.put_env(:ansible_relay, key, value)
            {key, :error} -> Application.delete_env(:ansible_relay, key)
          end)

          if conn && Process.alive?(conn) do
            {:ok, keys} = Redix.command(conn, ["KEYS", "rl:burst:*"])
            if keys != [], do: Redix.command(conn, ["DEL" | keys])
            Redix.stop(conn)
          end

          AbuseDetector.reset()
        end)

        {:ok, clock} = Agent.start_link(fn -> 1_000_000 end)

        Application.put_env(:ansible_relay, :abuse_detector_clock, fn ->
          Agent.get(clock, & &1)
        end)

        if @backend == :redis do
          Application.put_env(
            :ansible_relay,
            :abuse_limiter_adapter,
            AnsibleRelay.AbuseDetector.Redis
          )
        else
          Application.delete_env(:ansible_relay, :abuse_limiter_adapter)
        end

        # Isolate burst limits from the B2b long-window caps.
        high = %{per_minute: 100_000, per_hour: 100_000}

        Application.put_env(:ansible_relay, :content_window_limits, %{
          0 => high,
          1 => high,
          2 => high
        })

        AbuseDetector.reset()
        {:ok, clock: clock, redis: conn}
      end

      defp account(tier) do
        id = System.unique_integer([:positive])

        {:ok, account} =
          HostedCustody.register(%{
            handle: "rl_#{id}",
            auth_method: "email",
            auth_subject: "rl-#{id}@example.test"
          })

        case tier do
          0 -> :ok
          1 -> {:ok, _} = HostedQualifications.grant(account.did, "sms_otp", 1)
          2 -> {:ok, _} = HostedQualifications.grant(account.did, "passport_nfc", 2)
        end

        {:ok, session} = HostedCustody.create_session(account, "ios", "test")
        {account, session.token}
      end

      defp board(account) do
        {:ok, board} =
          Store.create_board(%{
            intent_id: Ecto.UUID.generate(),
            author_did: account.did,
            title: "RL #{System.unique_integer([:positive])}",
            description: "",
            tags: [],
            posting_policy: %{"min_post_tier" => 0}
          })

        board
      end

      defp request(method, path, body, token) do
        conn(method, path, Jason.encode!(body))
        |> put_req_header("content-type", "application/json")
        |> put_req_header("authorization", "Bearer " <> token)
        |> Router.call(@opts)
      end

      defp thread(token, board, n \\ 0) do
        request(
          :post,
          "/api/v3/content",
          %{
            "entity_type" => "thread",
            "entity_id" => "rl-#{System.unique_integer([:positive])}-#{n}",
            "payload" => %{
              "boardId" => board.hosted_board_id,
              "title" => "T#{n}",
              "content" => "B"
            }
          },
          token
        )
      end

      defp metric_lines do
        Metrics.render()
        |> String.split("\n")
        |> Enum.filter(&String.starts_with?(&1, "elix_content_rate_limit_checks_total{"))
      end

      defp counter(type, tier, result, window) do
        metric_lines()
        |> Enum.filter(fn line ->
          String.contains?(line, ~s(trust_tier="#{tier}")) and
            String.contains?(line, ~s(entity_type="#{type}")) and
            String.contains?(line, ~s(result="#{result}")) and
            String.contains?(line, ~s(window="#{window}"))
        end)
        |> Enum.map(fn line ->
          line |> String.split(" ") |> List.last() |> String.to_integer()
        end)
        |> Enum.sum()
      end

      defp ops_insert(token, board) do
        request(
          :post,
          "/api/v3/ops",
          %{
            "entity_type" => "thread",
            "entity_id" => "wr-#{System.unique_integer([:positive])}",
            "op_type" => "insert",
            "payload" => %{"boardId" => board.hosted_board_id, "title" => "T", "content" => "B"}
          },
          token
        )
      end

      for {tier, cap} <- [{0, 3}, {1, 5}, {2, 8}] do
        @tag parity: {tier, cap}
        test "Lv.#{tier} allows #{cap} writes, suspends for 60 seconds and refills", %{
          clock: clock,
          parity: context_matrix
        } do
          {tier, cap} = context_matrix
          {account, token} = account(tier)
          b = board(account)
          allowed = counter("thread", tier, "allowed", "none")
          throttled = counter("thread", tier, "throttled", "burst")

          assert AbuseDetector.content_policy(tier) == %{
                   capacity: cap,
                   refill_per_second: cap,
                   suspension_ms: 60_000
                 }

          statuses = for _ <- 1..cap, do: thread(token, b).status
          assert statuses == List.duplicate(201, cap)

          c = thread(token, b)
          assert c.status == 429
          assert get_resp_header(c, "retry-after") == ["60"]

          assert Jason.decode!(c.resp_body) == %{
                   "error" => "rate_limited",
                   "detail" => %{
                     "subject_type" => "did",
                     "reason" => "did_rate_limited",
                     "retry_after_ms" => 60_000
                   }
                 }

          assert counter("thread", tier, "allowed", "none") == allowed + cap
          assert counter("thread", tier, "throttled", "burst") == throttled + 1

          Agent.update(clock, &(&1 + 1_500))
          still = ops_insert(token, b)
          assert still.status == 429
          assert get_resp_header(still, "retry-after") == ["59"]
          assert Jason.decode!(still.resp_body)["detail"]["retry_after_ms"] == 58_500

          Agent.update(clock, &(&1 + 58_500))
          assert thread(token, b).status == 201

          for _ <- 1..(cap - 1), do: assert(thread(token, b).status == 201)
          assert thread(token, b).status == 429
        end

        @tag parity: {tier, cap}
        test "Lv.#{tier} refills #{cap} tokens per second", %{
          clock: clock,
          parity: context_matrix
        } do
          did = "did:example:parity-#{System.unique_integer([:positive])}"
          {tier, cap} = context_matrix
          for _ <- 1..cap, do: assert(:ok == AbuseDetector.check_content(did, tier))
          Agent.update(clock, &(&1 + 1_000))
          for _ <- 1..cap, do: assert(:ok == AbuseDetector.check_content(did, tier))

          assert {:error, :rate_limited, %{reason: "did_rate_limited", retry_after_ms: 60_000}} =
                   AbuseDetector.check_content(did, tier)

          for line <- metric_lines() do
            [_, labels] = Regex.run(~r/\{([^}]*)\}/, line)
            keys = labels |> String.split(",") |> Enum.map(&(&1 |> String.split("=") |> hd()))
            assert Enum.sort(keys) == ["entity_type", "result", "trust_tier", "window"]
            refute String.contains?(line, did)
          end
        end
      end

      test "Lv.1 and deletions share the DID bucket; other tiers' content buckets ignore deletions" do
        for tier <- [0, 2] do
          {account, token} = account(tier)
          b = board(account)
          created = thread(token, b)
          assert created.status == 201
          id = Jason.decode!(created.resp_body)["entity_id"]

          assert request(:delete, "/api/v3/content/thread/" <> id, %{}, token).status == 200

          cap = AbuseDetector.content_policy(tier).capacity
          for _ <- 1..(cap - 1), do: assert(thread(token, b).status == 201)
          assert thread(token, b).status == 429
        end

        {account1, token1} = account(1)
        b1 = board(account1)
        for _ <- 1..5, do: assert(:ok == AbuseDetector.check_did(account1.did))
        assert thread(token1, b1).status == 429
      end

      test "edits consume the B2 burst bucket on both backends, including through ops" do
        {account, token} = account(0)
        b = board(account)
        created = thread(token, b)
        assert created.status == 201
        id = Jason.decode!(created.resp_body)["entity_id"]
        payload = %{"boardId" => b.hosted_board_id, "title" => "Edited", "content" => "B"}

        assert request(:patch, "/api/v3/content/thread/" <> id, %{"payload" => payload}, token).status ==
                 200

        assert request(
                 :post,
                 "/api/v3/ops",
                 %{
                   "entity_type" => "thread",
                   "entity_id" => id,
                   "op_type" => "update",
                   "payload" => payload
                 },
                 token
               ).status == 202

        assert thread(token, b).status == 429
        c = request(:patch, "/api/v3/content/thread/" <> id, %{"payload" => payload}, token)
        assert c.status == 429

        # Deletion remains possible while the Lv.0 content bucket is suspended.
        assert request(:delete, "/api/v3/content/thread/" <> id, %{}, token).status == 200
      end

      test "tier changes restart the content bucket and configuration overrides apply" do
        did = "did:example:parity-tier-#{System.unique_integer([:positive])}"
        for _ <- 1..8, do: assert(:ok == AbuseDetector.check_content(did, 2))
        assert {:error, :rate_limited, _} = AbuseDetector.check_content(did, 2)
        for _ <- 1..3, do: assert(:ok == AbuseDetector.check_content(did, 0))
        assert {:error, :rate_limited, _} = AbuseDetector.check_content(did, 0)

        Application.put_env(:ansible_relay, :content_rate_limits, %{
          0 => %{capacity: 2, refill_per_second: 2, suspension_ms: 10_000},
          1 => %{capacity: 4, refill_per_second: 4}
        })

        other = did <> "-override"
        for _ <- 1..2, do: assert(:ok == AbuseDetector.check_content(other, 0))

        assert {:error, :rate_limited, %{retry_after_ms: 10_000}} =
                 AbuseDetector.check_content(other, 0)

        for _ <- 1..4, do: assert(:ok == AbuseDetector.check_content(other, 1))
        assert {:error, :rate_limited, _} = AbuseDetector.check_content(other, 1)
      end

      test "backend state is independent: clearing ETS does not reset Redis counts" do
        {account, token} = account(0)
        b = board(account)
        for _ <- 1..3, do: assert(thread(token, b).status == 201)

        :ets.delete_all_objects(:ansible_relay_abuse_detector)

        if @backend == :redis do
          refute :ets.member(:ansible_relay_abuse_detector, {:content, account.did})
          assert thread(token, b).status == 429
        else
          assert thread(token, b).status == 201
        end
      end

      if @backend == :redis do
        test "concurrent Redis checks admit exactly the tier capacity" do
          did = "did:example:parity-concurrent-#{System.unique_integer([:positive])}"

          results =
            1..30
            |> Enum.map(fn _ -> Task.async(fn -> AbuseDetector.check_content(did, 2) end) end)
            |> Task.await_many()

          assert Enum.count(results, &(&1 == :ok)) == 8
          assert Enum.count(results, &match?({:error, :rate_limited, _}, &1)) == 22
        end

        test "Redis defaults to server time and sets expiry on buckets" do
          Application.delete_env(:ansible_relay, :abuse_detector_clock)
          did = "did:example:parity-time-#{System.unique_integer([:positive])}"
          assert :ok == AbuseDetector.check_content(did, 0)
          assert {:ok, ttl} = Redix.command(:relay_redis, ["PTTL", "rl:burst:content:{#{did}}"])
          assert ttl > 0 and ttl <= 61_000
        end

        test "Redis outage fails open and records allowed metrics", %{redis: redis} do
          {account, token} = account(0)
          b = board(account)
          :ok = Redix.stop(redis)
          before = counter("thread", 0, "allowed", "none")

          for _ <- 1..5, do: assert(thread(token, b).status == 201)
          assert counter("thread", 0, "allowed", "none") == before + 5
          assert :ok == AbuseDetector.check_content(account.did, 2)
          assert :ok == AbuseDetector.check_content(account.did, 1)
        end
      end
    end
  end
end

defmodule AnsibleRelay.ContentBurstParityETSTest do
  use AnsibleRelay.ContentBurstParityCases, backend: :ets
end

defmodule AnsibleRelay.ContentBurstParityRedisTest do
  use AnsibleRelay.ContentBurstParityCases, backend: :redis
end
