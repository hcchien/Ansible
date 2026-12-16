# Run only under TestRelayProjection. The pipe replaces the private transport.
alias AnsibleRelay.CommunityBadge
%{"key" => key, "now" => now, "did" => did} = IO.read(:line) |> Jason.decode!()
source = fn ^did, nonce ->
  IO.puts(nonce)
  [raw, sig] = IO.read(:line) |> Jason.decode!()
  {:ok, Base.decode64!(raw), Base.decode64!(sig)}
end
{:ok, verifier} = CommunityBadge.start_link({Base.decode64!(key), source, fn -> now end})
for expected <- [%{}, %{community_verified: true}, %{}, %{}] do
  ^expected = CommunityBadge.read(verifier, did)
end
IO.puts("verified")
