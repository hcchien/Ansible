defmodule AnsibleRelay.ContentWindowRateLimitTest do
  use ExUnit.Case, async: false
  import Plug.Test
  import Plug.Conn, only: [put_req_header: 3, get_resp_header: 2]

  alias AnsibleRelay.{AbuseDetector, ContentWindowLimiter, HostedCustody, HostedQualifications}
  alias AnsibleRelay.{Metrics, Repo}
  alias AnsibleRelay.ForumHost.Store
  alias AnsibleRelay.Web.Router
  @opts Router.init([])

  @caps %{0 => {5, 30}, 1 => {10, 120}, 2 => {20, 300}}

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    AbuseDetector.reset()

    {:ok, clock} = Agent.start_link(fn -> 1_800_000_000_000 end)
    prev_clock = Application.get_env(:ansible_relay, :content_window_clock)
    prev_burst = Application.get_env(:ansible_relay, :content_rate_limits)
    prev_win = Application.get_env(:ansible_relay, :content_window_limits)
    Application.put_env(:ansible_relay, :content_window_clock, fn -> Agent.get(clock, & &1) end)

    on_exit(fn ->
      restore(:content_window_clock, prev_clock)
      restore(:content_rate_limits, prev_burst)
      restore(:content_window_limits, prev_win)
      AbuseDetector.reset()
    end)

    {:ok, clock: clock}
  end

  defp restore(key, nil), do: Application.delete_env(:ansible_relay, key)
  defp restore(key, val), do: Application.put_env(:ansible_relay, key, val)

  defp advance(clock, ms), do: Agent.update(clock, &(&1 + ms))

  # Large burst buckets so only the long windows can throttle.
  defp relax_burst do
    big = %{capacity: 100_000, refill_per_second: 100_000}

    Application.put_env(:ansible_relay, :content_rate_limits, %{
      0 => big,
      1 => big,
      2 => big,
      "1" => big
    })
  end

  defp account(tier) do
    id = System.unique_integer([:positive])

    {:ok, account} =
      HostedCustody.register(%{
        handle: "wl_#{id}",
        auth_method: "email",
        auth_subject: "wl-#{id}@example.test"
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
        title: "WL #{System.unique_integer([:positive])}",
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

  defp insert_thread(token, board) do
    request(
      :post,
      "/api/v3/content",
      %{
        "entity_type" => "thread",
        "entity_id" => "wl-#{System.unique_integer([:positive])}",
        "payload" => %{"boardId" => board.hosted_board_id, "title" => "T", "content" => "B"}
      },
      token
    )
  end

  defp metric_lines do
    Metrics.render()
    |> String.split("\n")
    |> Enum.filter(&String.starts_with?(&1, "elix_content_rate_limit_checks_total{"))
  end

  defp counter(tier, result, window) do
    Enum.find_value(metric_lines(), 0, fn line ->
      if String.contains?(line, ~s(trust_tier="#{tier}")) and
           String.contains?(line, ~s(entity_type="thread")) and
           String.contains?(line, ~s(result="#{result}")) and
           String.contains?(line, ~s(window="#{window}")) do
        line |> String.split(" ") |> List.last() |> String.to_integer()
      end
    end)
  end

  test "default long-window caps per tier" do
    assert ContentWindowLimiter.limits(0) == %{per_minute: 5, per_hour: 30}
    assert ContentWindowLimiter.limits(1) == %{per_minute: 10, per_hour: 120}
    assert ContentWindowLimiter.limits(2) == %{per_minute: 20, per_hour: 300}
    assert ContentWindowLimiter.limits(nil) == %{per_minute: 5, per_hour: 30}
  end

  for {tier, {per_min, _}} <- @caps do
    test "Lv.#{tier}: insert #{per_min + 1} within a minute is throttled by the minute cap", %{
      clock: clock
    } do
      relax_burst()
      tier = unquote(tier)
      per_min = unquote(per_min)
      {account, token} = account(tier)
      b = board(account)
      before = counter(tier, "throttled", "minute")

      for _ <- 1..per_min do
        assert insert_thread(token, b).status == 201
        advance(clock, 1_000)
      end

      c = insert_thread(token, b)
      assert c.status == 429
      body = Jason.decode!(c.resp_body)
      assert body["error"] == "rate_limited"
      assert body["detail"]["reason"] == "content_minute_limit"
      assert body["detail"]["window"] == "minute"
      # oldest insert was per_min seconds ago -> frees in 60 - per_min seconds
      expected_ms = 60_000 - per_min * 1_000
      assert body["detail"]["retry_after_ms"] == expected_ms
      assert get_resp_header(c, "retry-after") == [Integer.to_string(div(expected_ms, 1000))]
      assert counter(tier, "throttled", "minute") == before + 1

      # refused attempts are not counted: just before the window frees still 429
      advance(clock, expected_ms - 1)
      assert insert_thread(token, b).status == 429
      advance(clock, 1)
      assert insert_thread(token, b).status == 201
    end
  end

  for {tier, {per_min, per_hour}} <- @caps do
    test "Lv.#{tier}: hour cap #{per_hour} throttles even when the minute window is free", %{
      clock: clock
    } do
      relax_burst()
      tier = unquote(tier)
      per_min = unquote(per_min)
      per_hour = unquote(per_hour)
      {account, token} = account(tier)
      b = board(account)
      batches = div(per_hour, per_min)
      assert batches * per_min == per_hour

      for _ <- 1..batches do
        for _ <- 1..per_min, do: assert(insert_thread(token, b).status == 201)
        advance(clock, 61_000)
      end

      # elapsed: batches * 61 s < 1 h, minute window empty
      c = insert_thread(token, b)
      assert c.status == 429
      body = Jason.decode!(c.resp_body)
      assert body["detail"]["reason"] == "content_hour_limit"
      elapsed = batches * 61_000
      expected = 3_600_000 - elapsed
      assert body["detail"]["retry_after_ms"] == expected
      [ra] = get_resp_header(c, "retry-after")
      assert String.to_integer(ra) == div(expected + 999, 1000)

      advance(clock, expected)
      assert insert_thread(token, b).status == 201
    end
  end

  test "updates and deletes are not counted and are not blocked by the window caps", %{
    clock: clock
  } do
    relax_burst()
    {account, token} = account(0)
    b = board(account)
    created = insert_thread(token, b)
    assert created.status == 201
    id = Jason.decode!(created.resp_body)["entity_id"]

    for n <- 1..8 do
      r =
        request(
          :patch,
          "/api/v3/content/thread/" <> id,
          %{"payload" => %{"boardId" => b.hosted_board_id, "title" => "E#{n}", "content" => "B"}},
          token
        )

      assert r.status == 200, "update #{n}: #{r.status} #{r.resp_body}"
    end

    # only the first insert counted: 4 more inserts allowed, the 6th refused
    for _ <- 1..4, do: assert(insert_thread(token, b).status == 201)
    assert insert_thread(token, b).status == 429
    assert request(:delete, "/api/v3/content/thread/" <> id, %{}, token).status == 200
    advance(clock, 0)
  end

  test "burst bucket still applies on top of the windows" do
    {account, token} = account(0)
    b = board(account)
    for _ <- 1..3, do: assert(insert_thread(token, b).status == 201)
    c = insert_thread(token, b)
    assert c.status == 429
    assert Jason.decode!(c.resp_body)["detail"]["reason"] == "did_rate_limited"
  end

  test "burst-refused inserts are not counted in the windows" do
    {account, token} = account(0)
    b = board(account)
    for _ <- 1..3, do: assert(insert_thread(token, b).status == 201)
    assert insert_thread(token, b).status == 429
    assert [{_, stamps}] = :ets.lookup(:ansible_relay_content_windows, account.did)
    assert length(stamps) == 3
  end

  test "window caps are configurable", %{clock: clock} do
    relax_burst()
    Application.put_env(:ansible_relay, :content_window_limits, %{0 => %{per_minute: 2}})
    assert ContentWindowLimiter.limits(0) == %{per_minute: 2, per_hour: 30}
    {account, token} = account(0)
    b = board(account)
    for _ <- 1..2, do: assert(insert_thread(token, b).status == 201)
    assert insert_thread(token, b).status == 429
    advance(clock, 60_000)
    assert insert_thread(token, b).status == 201
  end

  test "metrics carry a window label and no identities" do
    relax_burst()
    {account, token} = account(1)
    b = board(account)
    a0 = counter(1, "allowed", "none")
    for _ <- 1..10, do: assert(insert_thread(token, b).status == 201)
    assert insert_thread(token, b).status == 429
    assert counter(1, "allowed", "none") == a0 + 10

    lines = metric_lines()
    assert lines != []
    refute Enum.any?(lines, &String.contains?(&1, account.did))
    refute Enum.any?(lines, &String.contains?(&1, "did:"))

    for line <- lines do
      [_, labels] = Regex.run(~r/\{([^}]*)\}/, line)
      keys = labels |> String.split(",") |> Enum.map(&(&1 |> String.split("=") |> hd()))
      assert Enum.sort(keys) == ["entity_type", "result", "trust_tier", "window"]
    end
  end

  test "ETS sweep drops window entries idle for more than an hour", %{clock: clock} do
    did = "did:example:wl-sweep"
    assert :ok = ContentWindowLimiter.check(did, 0)
    :ok = ContentWindowLimiter.record(did)
    advance(clock, 3_599_000)
    ContentWindowLimiter.sweep()
    assert :ets.member(:ansible_relay_content_windows, did)
    advance(clock, 1_001)
    ContentWindowLimiter.sweep()
    refute :ets.member(:ansible_relay_content_windows, did)
  end
end
