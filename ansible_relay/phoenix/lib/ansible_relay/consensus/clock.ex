defmodule AnsibleRelay.Consensus.Clock do
  use GenServer
  alias AnsibleRelay.Consensus
  def start_link(_), do: GenServer.start_link(__MODULE__, nil)

  def init(_) do
    Process.send_after(self(), :tick, 15_000)
    {:ok, nil}
  end

  def handle_info(:tick, s) do
    if (System.get_env("CONSENSUS_SOCKET") || System.get_env("CONSENSUS_STATS_URL")) &&
         !Application.get_env(:ansible_relay, :manual_consensus_clock, false),
       do: Consensus.tick()

    Process.send_after(self(), :tick, 30_000)
    {:noreply, s}
  end

  def surge?(times, started, now) do
    bins =
      for i <- 0..8, do: Enum.count(times, &(&1 > now - (i + 1) * 900 and &1 <= now - i * 900))

    [b | tail] = bins
    [_, _, _, x, y, _, _, _] = Enum.sort(tail)
    if now - started < 8100, do: b >= 60, else: b >= 30 and b >= max(4, 2 * (x + y))
  end

  def review(t, now) do
    high =
      Enum.any?(t["first"], fn {_, entries} -> surge?(Map.values(entries), t["created"], now) end)

    cond do
      t["review"] != nil and now - t["review"] >= 86400 ->
        release(t, now, "review_timeout")

      high and t["armed"] ->
        t
        |> Map.merge(%{"review" => now, "armed" => false, "quiet" => 0})
        |> log(now, "surge_review")

      high ->
        Map.put(t, "quiet", 0)

      true ->
        Map.merge(t, %{
          "quiet" => t["quiet"] + 1,
          "armed" => is_nil(t["review"]) and t["quiet"] >= 1
        })
    end
  end

  def release(t, now, reason),
    do:
      t
      |> Map.merge(%{"review" => nil, "armed" => false, "quiet" => 0, "next_report" => now})
      |> log(now, reason)

  def log(t, now, code),
    do:
      update_in(
        t["audit"],
        &[
          %{
            "id" => Ecto.UUID.generate(),
            "action" => code,
            "at" => now,
            "reason_code" => code,
            "target_id" => t["id"]
          }
          | &1
        ]
      )
end
