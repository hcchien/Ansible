defmodule AnsibleRelay.ContentTierRateLimitTest do
  use ExUnit.Case, async: false
  use Plug.Test

  alias AnsibleRelay.{AbuseDetector, HostedCustody, HostedQualifications, Metrics, Repo}
  alias AnsibleRelay.ForumHost.Store
  alias AnsibleRelay.Web.Router
  @opts Router.init([])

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

    Enum.reduce_while(1..20, 0, fn n, acc ->
      case thread(token, b, n) do
        %{status: 201} -> {:cont, acc + 1}
        %{status: 429} = c -> {:halt, {acc, c}}
        other -> flunk("unexpected status #{other.status}: #{other.resp_body}")
      end
    end)
  end

  defp counter(tier, type, result) do
    Metrics.render()
    |> String.split("\n")
    |> Enum.find_value(0, fn line ->
      if String.starts_with?(line, "elix_content_rate_limit_checks_total{") and
           String.contains?(line, ~s(trust_tier="#{tier}")) and
           String.contains?(line, ~s(entity_type="#{type}")) and
           String.contains?(line, ~s(result="#{result}")) do
        line |> String.split(" ") |> List.last() |> String.to_integer()
      end
    end)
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
      assert Enum.sort(keys) == ["entity_type", "result", "trust_tier"]
    end
  end

  test "tier resolution uses effective trust tier only" do
    assert AbuseDetector.content_tier(nil) == 0
    assert AbuseDetector.content_tier("verified_human") == 0
    {account, _} = account(2)
    assert HostedQualifications.current(account.did).trust_tier == 2
  end
end
