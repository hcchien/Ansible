defmodule AnsibleRelay.V3LaunchSeedingMetricsTest do
  use ExUnit.Case, async: false
  use Plug.Test

  alias AnsibleRelay.{HostedCustody, Metrics, ProductPulse, Repo, V3Seeder}
  alias AnsibleRelay.Db.ReadFeedItem
  alias AnsibleRelay.Web.Router

  @router_opts Router.init([])

  setup do
    Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual)
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    :ok
  end

  test "V3Seeder idempotently seeds 6 topic boards and welcome threads immediately readable on Read Plane" do
    assert {:ok, run1} = V3Seeder.seed!()
    assert length(run1.boards) == 6
    assert Enum.all?(run1.boards, &(&1.thread == :created))

    # Second run must be completely idempotent (zero duplicate threads).
    assert {:ok, run2} = V3Seeder.seed!()
    assert length(run2.boards) == 6
    assert Enum.all?(run2.boards, &(&1.thread == :existing))

    # Welcome threads are immediately readable via /api/v1/explore
    explore = conn(:get, "/api/v1/explore") |> Router.call(@router_opts)
    assert explore.status == 200
    items = Jason.decode!(explore.resp_body)["items"]
    assert length(items) >= 6
    assert Enum.any?(items, &(&1["payload"]["title"] =~ "歡迎來到 Elix"))
  end

  test "ProductPulse samples V3 Lv.1/Lv.2 conversion ratios and verified-human 7d retention on /metrics" do
    {:ok, lv0} = HostedCustody.register(%{handle: "m_lv0", auth_method: "email", auth_subject: "m0@test.dev"})
    {:ok, lv1} = HostedCustody.register(%{handle: "m_lv1", auth_method: "email", auth_subject: "m1@test.dev"})
    {:ok, lv2} = HostedCustody.register(%{handle: "m_lv2", auth_method: "email", auth_subject: "m2@test.dev"})
    {:ok, _} = HostedCustody.set_trust_tier(lv1.did, 1)
    {:ok, _} = HostedCustody.set_trust_tier(lv2.did, 2)

    # Seed one old post (>7d ago) and one recent post (now) for lv2 to test verified-human retention
    old_time = DateTime.add(DateTime.utc_now(), -10 * 86_400, :second)
    recent_time = DateTime.utc_now()

    %ReadFeedItem{}
    |> ReadFeedItem.changeset(%{
      op_id: "op_ret_old",
      log_id: 9001,
      author_did: lv2.did,
      entity_type: "post",
      entity_id: "p_old",
      payload: %{"content" => "old"},
      reputation_tier: "verified_human",
      trust_tier: 2,
      created_at: old_time
    })
    |> Repo.insert!()

    %ReadFeedItem{}
    |> ReadFeedItem.changeset(%{
      op_id: "op_ret_new",
      log_id: 9002,
      author_did: lv2.did,
      entity_type: "post",
      entity_id: "p_new",
      payload: %{"content" => "new"},
      reputation_tier: "verified_human",
      trust_tier: 2,
      created_at: recent_time
    })
    |> Repo.insert!()

    assert lv0.trust_tier == 0
    assert :ok = ProductPulse.sample()

    rendered = Metrics.render()
    assert rendered =~ "elix_v3_hosted_accounts{trust_tier=\"0\"} 1"
    assert rendered =~ "elix_v3_hosted_accounts{trust_tier=\"1\"} 1"
    assert rendered =~ "elix_v3_hosted_accounts{trust_tier=\"2\"} 1"
    assert rendered =~ "elix_v3_lv1_conversion_ratio 0.6667"
    assert rendered =~ "elix_v3_lv2_conversion_ratio 0.3333"
    assert rendered =~ "elix_v3_verified_human_returning_authors{window=\"7d\"} 1"
  end
end
