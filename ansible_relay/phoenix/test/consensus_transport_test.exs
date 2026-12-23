defmodule AnsibleRelay.ConsensusTransportTest do
  use ExUnit.Case, async: true

  test "both publication dependencies use HTTP/1 on cold start without changing APNs" do
    env = %{
      "EDITORIAL_MESH_URL" => "https://mesh-feed-api-example.run.app",
      "CONSENSUS_STATS_URL" => "https://elix-topic-stats-example.run.app"
    }

    pools = AnsibleRelay.Application.finch_pools(&env[&1])
    for url <- Map.values(env), do: assert(pools[url] == [protocols: [:http1]])
    assert pools[:default] == [protocols: [:http2]]

    assert Map.drop(pools, Map.values(env)) ==
             AnsibleRelay.Application.finch_pools(fn _ -> nil end)
  end
end
