defmodule AnsibleRelay.CommunityBadgeTest do
  use ExUnit.Case, async: true
  alias AnsibleRelay.CommunityBadge

  test "fresh signed consent only, no replay after invalidation, no trust claims" do
    {pk, sk} = :crypto.generate_key(:eddsa, :ed25519)
    {:ok, control} = Agent.start_link(fn -> {1, false, 1001} end)

    source = fn did, nonce ->
      {v, show, until} = Agent.get(control, & &1)
      raw = Jason.encode!(["elix:cv:status:v1", did, nonce, v, show, until])
      {:ok, raw, :crypto.sign(:eddsa, :none, raw, [sk, :ed25519])}
    end

    pid = start_supervised!({CommunityBadge, {pk, source, fn -> 1000 end}})
    did = "did:example:subject"
    assert CommunityBadge.read(pid, did) == %{}

    for {event, expected} <- [
          {{2, true, 1010}, %{community_verified: true}},
          {{3, false, 1010}, %{}},
          {{2, true, 1010}, %{}},
          {{3, true, 1010}, %{}},
          {{4, true, 999}, %{}},
          {:offline, %{}}
        ] do
      Agent.update(control, fn _ -> event end)
      assert CommunityBadge.read(pid, did) == expected
    end

    assert CommunityBadge.read(pid, "did:elix:production") == %{}
  end
end
