defmodule AnsibleRelay.ContentTierRateLimitTest do
  use ExUnit.Case, async: false
  import Plug.Test
  import Plug.Conn, only: [put_req_header: 3, get_resp_header: 2]

  alias AnsibleRelay.{AbuseDetector, HostedCustody, HostedQualifications, Metrics, Repo}
  alias AnsibleRelay.ForumHost.Store
  alias AnsibleRelay.Web.Router
  @opts Router.init([])

  # Mirrors the existing external adapter contract. No tier-specific callback.
  defmodule LegacyAdapter do
    def check(:did, did, policy) do
      send(self(), {:shared_check, did, policy})

      {:error, :rate_limited,
       %{subject_type: "did", reason: "did_rate_limited", retry_after_ms: 1201}}
    end
  end

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    AbuseDetector.reset()
    on_exit(fn -> AbuseDetector.reset() end)
    :ok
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

  defp thread(token, board, n) do
    request(
      :post,
      "/api/v3/content",
      %{
        "entity_type" => "thread",
        "entity_id" => "rl-#{System.unique_integer([:positive])}-#{n}",
        "payload" => %{"boardId" => board.hosted_board_id, "title" => "T#{n}", "content" => "B"}
      },
      token
    )
  end

  # Number of consecutive thread writes accepted before the first 429.
  defp burst(tier) do
    {account, token} = account(tier)
    b = board(account)
    previous = Application.fetch_env(:ansible_relay, :abuse_detector_clock)
    frozen = System.monotonic_time(:millisecond)
    # Keep slow test runs from refilling tokens between consecutive writes.
    Application.put_env(:ansible_relay, :abuse_detector_clock, fn -> frozen end)

    try do
      Enum.reduce_while(1..20, 0, fn n, acc ->
        case thread(token, b, n) do
          %{status: 201} -> {:cont, acc + 1}
          %{status: 429} = c -> {:halt, {acc, c}}
          other -> flunk("unexpected status #{other.status}: #{other.resp_body}")
        end
      end)
    after
      case previous do
        {:ok, clock} -> Application.put_env(:ansible_relay, :abuse_detector_clock, clock)
        :error -> Application.delete_env(:ansible_relay, :abuse_detector_clock)
      end
    end
  end

  defp counter(tier, type, result) do
    Metrics.render()
    |> String.split("\n")
    |> Enum.filter(fn line ->
      String.starts_with?(line, "elix_content_rate_limit_checks_total{") and
        String.contains?(line, ~s(trust_tier="#{tier}")) and
        String.contains?(line, ~s(entity_type="#{type}")) and
        String.contains?(line, ~s(result="#{result}"))
    end)
    # B2b adds a window label, so sum every window series of this result.
    |> Enum.map(fn line -> line |> String.split(" ") |> List.last() |> String.to_integer() end)
    |> Enum.sum()
  end

  test "default policies: Lv.0 stricter, Lv.1 current DID policy, Lv.2 looser" do
    assert AbuseDetector.content_policy(0).capacity == 3
    assert AbuseDetector.content_policy(0).refill_per_second == 3

    assert AbuseDetector.content_policy(1) == %{
             capacity: 5,
             refill_per_second: 5,
             suspension_ms: 60_000
           }

    assert AbuseDetector.content_policy(2).capacity == 8
    assert AbuseDetector.content_policy(2).refill_per_second == 8
  end

  test "other external adapters keep the existing DID policy at every tier" do
    previous = Application.fetch_env(:ansible_relay, :abuse_limiter_adapter)
    Application.put_env(:ansible_relay, :abuse_limiter_adapter, LegacyAdapter)

    on_exit(fn ->
      case previous do
        :error -> Application.delete_env(:ansible_relay, :abuse_limiter_adapter)
        {:ok, adapter} -> Application.put_env(:ansible_relay, :abuse_limiter_adapter, adapter)
      end
    end)

    for tier <- 0..2 do
      {account, token} = account(tier)
      did = account.did
      response = thread(token, board(account), 1)
      assert response.status == 429
      assert get_resp_header(response, "retry-after") == ["2"]
      assert_received {:shared_check, ^did, %{capacity: 5, refill_per_second: 5}}
      refute :ets.member(:ansible_relay_abuse_detector, {:content, did})
    end
  end

  test "revocation changes the effective tier on an existing session" do
    {account, token} = account(2)
    b = board(account)
    assert thread(token, b, 0).status == 201
    assert {:ok, _} = HostedQualifications.invalidate(account.did, "passport_nfc", "revoked")
    for n <- 1..3, do: assert(thread(token, b, n).status == 201)
    response = thread(token, b, 4)
    assert response.status == 429
    assert get_resp_header(response, "retry-after") == ["60"]
  end

  test "sweep retains suspended tier buckets and frees expired idle buckets" do
    for tier <- [0, 2] do
      did = "did:example:sweep-#{tier}"

      for _ <- 1..AbuseDetector.content_policy(tier).capacity,
          do: assert(:ok = AbuseDetector.check_content(did, tier))

      assert {:error, :rate_limited, %{retry_after_ms: 60_000}} =
               AbuseDetector.check_content(did, tier)

      table = :ansible_relay_abuse_detector
      key = {:content, did}
      assert [{^key, _, _, until, ^tier}] = :ets.lookup(table, key)
      earlier = System.monotonic_time(:millisecond) - 61_000
      :ets.insert(table, {key, 0.0, earlier, until, tier})
      AbuseDetector.sweep_now()
      assert {:error, :rate_limited, _} = AbuseDetector.check_content(did, tier)
      :ets.insert(table, {key, 0.0, earlier, earlier + 60_000, tier})
      AbuseDetector.sweep_now()
      refute :ets.member(table, key)
      assert :ok = AbuseDetector.check_content(did, tier)
    end
  end

  test "Lv.0 is throttled sooner than before (4th burst write)" do
    assert {3, c} = burst(0)
    body = Jason.decode!(c.resp_body)
    assert body["error"] == "rate_limited"
    assert body["detail"]["reason"] == "did_rate_limited"
    assert [retry] = get_resp_header(c, "retry-after")
    assert String.to_integer(retry) in 1..60
  end

  test "Lv.1 keeps the current behaviour (5 burst writes, 6th throttled)" do
    assert {5, c} = burst(1)
    assert Jason.decode!(c.resp_body)["detail"]["reason"] == "did_rate_limited"
  end

  test "Lv.1 shares the existing per-DID bucket with other DID-limited writes" do
    {account, token} = account(1)
    b = board(account)
    for _ <- 1..5, do: assert(:ok = AbuseDetector.check_did(account.did))
    assert thread(token, b, 1).status == 429
  end

  test "Lv.2 is looser (8 burst writes, 9th throttled)" do
    assert {8, _} = burst(2)
  end

  test "posts, comments and threads share the ETS limit across V3 routes, deletes stay separate" do
    {account, token} = account(0)
    created = thread(token, board(account), 1)
    assert created.status == 201
    id = Jason.decode!(created.resp_body)["entity_id"]
    payload = %{"threadId" => id, "content" => "reply"}
    post = %{"entity_type" => "post", "payload" => payload}
    comment = %{"entity_type" => "comment", "payload" => payload, "op_type" => "insert"}

    assert request(:post, "/api/v3/content", post, token).status == 201
    assert request(:post, "/api/v3/ops", comment, token).status == 202
    limited = request(:post, "/api/v3/ops", comment, token)
    assert limited.status == 429
    assert get_resp_header(limited, "retry-after") == ["60"]
    assert request(:post, "/api/v3/content", post, token).status == 429
    assert request(:delete, "/api/v3/content/thread/" <> id, %{}, token).status == 200
  end

  test "non post/comment writes (reactions) keep the shared capacity-5 DID bucket even for Lv.0" do
    {account, token} = account(0)
    b = board(account)

    created = thread(token, b, 0)
    assert created.status == 201
    id = Jason.decode!(created.resp_body)["entity_id"]

    statuses =
      for n <- 1..6 do
        request(
          :post,
          "/api/v3/content",
          %{
            "entity_type" => "reaction",
            "entity_id" => "rl-react-#{System.unique_integer([:positive])}-#{n}",
            "payload" => %{"targetId" => id, "targetType" => "thread", "reaction" => "like"}
          },
          token
        ).status
      end

    # Whatever the reaction validation outcome, the 6th reaction attempt must be
    # throttled by the unchanged capacity-5 DID bucket (Lv.0 content tier is 3,
    # and one thread already consumed a content token, not a DID token).
    assert List.last(statuses) == 429
    assert Enum.count(statuses, &(&1 == 429)) == 1
  end

  test "per-tier policies are configurable" do
    prev = Application.get_env(:ansible_relay, :content_rate_limits)

    Application.put_env(:ansible_relay, :content_rate_limits, %{
      0 => %{capacity: 2, refill_per_second: 2},
      2 => %{capacity: 6, refill_per_second: 6}
    })

    try do
      assert {2, _} = burst(0)
      AbuseDetector.reset()
      assert {6, _} = burst(2)
    after
      Application.put_env(:ansible_relay, :content_rate_limits, prev)
    end
  end

  test "metrics count allowed and throttled attempts per tier without identities or content" do
    a0 = counter(0, "thread", "allowed")
    t0 = counter(0, "thread", "throttled")
    {account, _token} = account(0)
    assert {3, _} = burst(0)
    assert counter(0, "thread", "allowed") == a0 + 3
    assert counter(0, "thread", "throttled") == t0 + 1

    lines =
      Metrics.render()
      |> String.split("\n")
      |> Enum.filter(&String.starts_with?(&1, "elix_content_rate_limit_checks_total{"))

    assert lines != []
    refute Enum.any?(lines, &String.contains?(&1, account.did))
    refute Enum.any?(lines, &String.contains?(&1, "did:"))

    for line <- lines do
      [_, labels] = Regex.run(~r/\{([^}]*)\}/, line)
      keys = labels |> String.split(",") |> Enum.map(&(&1 |> String.split("=") |> hd()))
      assert Enum.sort(keys) == ["entity_type", "result", "trust_tier", "window"]
    end
  end

  test "tier resolution uses effective trust tier only" do
    assert AbuseDetector.content_tier(nil) == 0
    assert AbuseDetector.content_tier("verified_human") == 0
    {account, _} = account(2)
    assert HostedQualifications.current(account.did).trust_tier == 2
  end
end
