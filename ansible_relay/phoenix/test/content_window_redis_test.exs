defmodule AnsibleRelay.ContentWindowRedisTest do
  @moduledoc """
  Local Redis integration test for the B2b long-window caps.

  Excluded by default. Run against a throwaway local Redis, e.g.:

      redis-server --port 6390 --save "" --appendonly no --daemonize yes
      REDIS_TEST_URL=redis://127.0.0.1:6390 POSTGRES_USER="$USER" POSTGRES_PASSWORD=postgres \
        POSTGRES_DB=ansible_relay_b2c_combined_test mix test --include redis
      redis-cli -p 6390 shutdown nosave
  """
  use ExUnit.Case, async: false
  import Plug.Test
  import Plug.Conn, only: [put_req_header: 3, get_resp_header: 2]

  @moduletag :redis

  alias AnsibleRelay.{AbuseDetector, ContentWindowLimiter, HostedCustody, HostedQualifications}
  alias AnsibleRelay.ForumHost.Store
  alias AnsibleRelay.Repo
  alias AnsibleRelay.Web.Router
  @opts Router.init([])

  setup_all do
    url = System.get_env("REDIS_TEST_URL") || flunk("REDIS_TEST_URL is required for :redis tests")
    {:ok, conn} = Redix.start_link(url, name: :relay_redis)
    Process.unlink(conn)
    on_exit(fn -> if Process.alive?(conn), do: Redix.stop(conn) end)
    :ok
  end

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    {:ok, _} = Redix.command(:relay_redis, ["FLUSHDB"])
    AbuseDetector.reset()

    {:ok, clock} = Agent.start_link(fn -> 1_800_000_000_000 end)
    prev_clock = Application.get_env(:ansible_relay, :content_window_clock)
    prev_adapter = Application.get_env(:ansible_relay, :abuse_limiter_adapter)
    prev_burst = Application.get_env(:ansible_relay, :abuse_detector)
    prev_content = Application.get_env(:ansible_relay, :content_rate_limits)
    Application.put_env(:ansible_relay, :content_window_clock, fn -> Agent.get(clock, & &1) end)
    Application.put_env(:ansible_relay, :abuse_limiter_adapter, AnsibleRelay.AbuseDetector.Redis)
    big = %{capacity: 100_000, refill_per_second: 100_000}
    # Relax all tiers' burst buckets so only the long windows throttle.
    Application.put_env(:ansible_relay, :content_rate_limits, %{0 => big, 1 => big, 2 => big})
    # Lv.1 also shares the ordinary DID policy below.
    Application.put_env(:ansible_relay, :abuse_detector, %{
      did: %{capacity: 100_000, refill_per_second: 100_000, suspension_ms: 60_000},
      peer: %{capacity: 20, refill_per_second: 20, suspension_ms: 60_000}
    })

    on_exit(fn ->
      restore(:content_window_clock, prev_clock)
      restore(:abuse_limiter_adapter, prev_adapter)
      restore(:abuse_detector, prev_burst)
      restore(:content_rate_limits, prev_content)
      AbuseDetector.reset()
    end)

    {:ok, clock: clock}
  end

  defp restore(key, nil), do: Application.delete_env(:ansible_relay, key)
  defp restore(key, val), do: Application.put_env(:ansible_relay, key, val)

  defp account(tier) do
    id = System.unique_integer([:positive])

    {:ok, account} =
      HostedCustody.register(%{
        handle: "wr_#{id}",
        auth_method: "email",
        auth_subject: "wr-#{id}@example.test"
      })

    if tier == 1, do: {:ok, _} = HostedQualifications.grant(account.did, "sms_otp", 1)
    if tier == 2, do: {:ok, _} = HostedQualifications.grant(account.did, "passport_nfc", 2)
    {:ok, session} = HostedCustody.create_session(account, "ios", "test")
    {account, session.token}
  end

  defp board(account) do
    {:ok, board} =
      Store.create_board(%{
        intent_id: Ecto.UUID.generate(),
        author_did: account.did,
        title: "WR #{System.unique_integer([:positive])}",
        description: "",
        tags: [],
        posting_policy: %{"min_post_tier" => 0}
      })

    board
  end

  defp insert_thread(token, board) do
    conn(
      :post,
      "/api/v3/content",
      Jason.encode!(%{
        "entity_type" => "thread",
        "entity_id" => "wr-#{System.unique_integer([:positive])}",
        "payload" => %{"boardId" => board.hosted_board_id, "title" => "T", "content" => "B"}
      })
    )
    |> put_req_header("content-type", "application/json")
    |> put_req_header("authorization", "Bearer " <> token)
    |> Router.call(@opts)
  end

  test "Redis backend enforces the Lv.0 minute cap with sliding window and Retry-After", %{
    clock: clock
  } do
    {account, token} = account(0)
    b = board(account)

    for _ <- 1..5 do
      assert insert_thread(token, b).status == 201
      Agent.update(clock, &(&1 + 1_000))
    end

    # state lives in Redis, not ETS
    refute :ets.member(:ansible_relay_content_windows, account.did)
    assert {:ok, 5} = Redix.command(:relay_redis, ["ZCARD", "rl:contentwin:" <> account.did])
    assert {:ok, ttl} = Redix.command(:relay_redis, ["PTTL", "rl:contentwin:" <> account.did])
    assert ttl > 0 and ttl <= 3_600_000

    c = insert_thread(token, b)
    assert c.status == 429
    body = Jason.decode!(c.resp_body)
    assert body["error"] == "rate_limited"
    assert body["detail"]["reason"] == "content_minute_limit"
    assert body["detail"]["retry_after_ms"] == 55_000
    assert get_resp_header(c, "retry-after") == ["55"]

    # sliding: only the oldest insert leaves the minute window after 55 s
    Agent.update(clock, &(&1 + 55_000))
    assert insert_thread(token, b).status == 201
    assert insert_thread(token, b).status == 429
  end

  test "Redis backend enforces the Lv.2 hour cap", %{clock: clock} do
    {account, token} = account(2)
    b = board(account)

    for _ <- 1..15 do
      for _ <- 1..20, do: assert(insert_thread(token, b).status == 201)
      Agent.update(clock, &(&1 + 61_000))
    end

    c = insert_thread(token, b)
    assert c.status == 429
    body = Jason.decode!(c.resp_body)
    assert body["detail"]["reason"] == "content_hour_limit"
    assert body["detail"]["retry_after_ms"] == 3_600_000 - 15 * 61_000

    Agent.update(clock, &(&1 + 3_600_000 - 15 * 61_000))
    assert insert_thread(token, b).status == 201
  end

  test "Redis backend enforces minute and hour caps for every tier over HTTP", %{clock: clock} do
    for {tier, minute, hour} <- [{0, 5, 30}, {1, 10, 120}, {2, 20, 300}] do
      now = Agent.get(clock, & &1)

      for {window, cap} <- [{"minute", minute}, {"hour", hour}] do
        {account, token} = account(tier)
        b = board(account)
        key = "rl:contentwin:" <> account.did

        # Seed all but one earlier insert. Minute entries are current; hour
        # entries are two minutes old so only the hour cap applies.
        score = if window == "minute", do: now, else: now - 120_000
        args = Enum.flat_map(1..(cap - 1), fn n -> [to_string(score), "seed-#{n}"] end)
        {:ok, _} = Redix.command(:relay_redis, ["ZADD", key | args])

        assert insert_thread(token, b).status == 201
        c = insert_thread(token, b)
        assert c.status == 429
        detail = Jason.decode!(c.resp_body)["detail"]
        assert detail["reason"] == "content_#{window}_limit"
        assert detail["window"] == window
        expected = if window == "minute", do: 60_000, else: 3_600_000 - 120_000
        assert detail["retry_after_ms"] == expected
        assert get_resp_header(c, "retry-after") == [to_string(div(expected, 1000))]
      end
    end
  end

  test "Redis default burst limits still apply alongside long-window caps" do
    Application.put_env(:ansible_relay, :content_rate_limits, %{
      0 => %{capacity: 3, refill_per_second: 3, suspension_ms: 60_000},
      2 => %{capacity: 8, refill_per_second: 8, suspension_ms: 60_000}
    })

    {account, token} = account(0)
    b = board(account)
    for _ <- 1..3, do: assert(insert_thread(token, b).status == 201)
    c = insert_thread(token, b)
    assert c.status == 429
    assert Jason.decode!(c.resp_body)["detail"]["reason"] == "did_rate_limited"

    lines =
      AnsibleRelay.Metrics.render()
      |> String.split("\n")
      |> Enum.filter(&String.starts_with?(&1, "elix_content_rate_limit_checks_total{"))

    assert Enum.any?(lines, fn line ->
             String.contains?(line, ~s(trust_tier="0")) and
               String.contains?(line, ~s(result="throttled")) and
               String.contains?(line, ~s(window="burst"))
           end)

    assert {:ok, 3} = Redix.command(:relay_redis, ["ZCARD", "rl:contentwin:" <> account.did])
  end

  test "Redis window state is shared: counts persist across local ETS resets" do
    did = "did:example:wr-shared"

    for _ <- 1..5 do
      assert :ok = ContentWindowLimiter.check(did, 0)
      :ok = ContentWindowLimiter.record(did)
    end

    AbuseDetector.reset()

    assert {:error, :rate_limited, %{reason: "content_minute_limit"}} =
             ContentWindowLimiter.check(did, 0)
  end
end
