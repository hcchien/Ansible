defmodule AnsibleRelay.ContentWindowLimiter do
  @moduledoc """
  B2b: long-window caps on ordinary content INSERTS (thread, post, comment),
  per account (DID) and effective trust tier, in addition to the B2 burst
  token buckets.

  Defaults (HC approved): Lv.0 5/min and 30/h, Lv.1 10/min and 120/h,
  Lv.2 20/min and 300/h. Configurable via
  `config :ansible_relay, :content_window_limits, %{tier => %{per_minute: n, per_hour: n}}`.

  Algorithm: sliding-window log. Every admitted insert records its timestamp;
  an insert is refused when the number of recorded inserts in
  `(now - 60s, now]` has reached the minute cap, or in `(now - 3600s, now]`
  the hour cap. Unlike a fixed window there is no boundary burst (at most
  cap inserts in ANY 60 s / 3600 s span). Retry-After is the time until the
  oldest insert inside the exceeded window leaves it.

  Backends:
    * ETS (default): one entry per DID in `:ansible_relay_content_windows`,
      a list of timestamps (ms). Entries idle for more than an hour are
      dropped by `sweep/0`, called from the AbuseDetector periodic sweep.
    * Redis (when `abuse_limiter_adapter` is `AbuseDetector.Redis`): a sorted
      set per DID, shared across instances, updated atomically by Lua.
      Fails open like the existing Redis limiter.

  `check/2` only inspects; `record/1` stores an admitted insert, so an
  insert refused by the burst bucket is not counted. Concurrent requests for
  the same DID may race slightly between check and record (ETS only).

  The clock is wall-clock milliseconds and can be overridden in tests with
  `config :ansible_relay, :content_window_clock, fun/0`.
  """

  alias AnsibleRelay.AbuseDetector

  @app :ansible_relay
  @table :ansible_relay_content_windows
  @minute_ms 60_000
  @hour_ms 3_600_000

  @defaults %{
    0 => %{per_minute: 5, per_hour: 30},
    1 => %{per_minute: 10, per_hour: 120},
    2 => %{per_minute: 20, per_hour: 300}
  }

  @type window :: :minute | :hour

  @doc "Resolved caps for a tier: %{per_minute: n, per_hour: n}."
  def limits(tier) do
    tier = AbuseDetector.content_tier(tier)
    defaults = Map.fetch!(@defaults, tier)
    cfg = Application.get_env(@app, :content_window_limits, %{})

    tier_cfg =
      (is_map(cfg) && (Map.get(cfg, tier) || Map.get(cfg, Integer.to_string(tier)))) || %{}

    tier_cfg = if is_map(tier_cfg), do: tier_cfg, else: %{}

    %{
      per_minute: pick(tier_cfg, :per_minute, defaults.per_minute),
      per_hour: pick(tier_cfg, :per_hour, defaults.per_hour)
    }
  end

  defp pick(cfg, key, default) do
    case Map.get(cfg, key, Map.get(cfg, Atom.to_string(key))) do
      v when is_integer(v) and v > 0 -> v
      _ -> default
    end
  end

  @doc "Inspect the windows without recording. :ok or a rate-limit decision."
  @spec check(String.t(), integer() | nil) :: :ok | {:error, :rate_limited, map()}
  def check(did, tier) when is_binary(did) do
    tier = AbuseDetector.content_tier(tier)
    %{per_minute: m, per_hour: h} = limits(tier)
    now = now_ms()

    result =
      if redis?() do
        AnsibleRelay.AbuseDetector.Redis.window_check(did, now, m, h)
      else
        ets_check(did, now, m, h)
      end

    case result do
      :ok -> :ok
      {window, retry_ms} -> limited(window, retry_ms)
    end
  end

  @doc "Record an admitted insert."
  @spec record(String.t()) :: :ok
  def record(did) when is_binary(did) do
    now = now_ms()

    if redis?() do
      AnsibleRelay.AbuseDetector.Redis.window_record(did, now)
    else
      ets_record(did, now)
    end
  end

  @doc "Current time in ms used by the windows."
  def now_ms do
    case Application.get_env(@app, :content_window_clock) do
      fun when is_function(fun, 0) -> fun.()
      _ -> System.system_time(:millisecond)
    end
  end

  defp redis? do
    Application.get_env(@app, :abuse_limiter_adapter) == AnsibleRelay.AbuseDetector.Redis
  end

  defp limited(window, retry_ms) do
    {:error, :rate_limited,
     %{
       subject_type: "did",
       reason: "content_#{window}_limit",
       window: Atom.to_string(window),
       retry_after_ms: max(retry_ms, 1)
     }}
  end

  # --- ETS backend ---

  def ensure_table do
    case :ets.whereis(@table) do
      :undefined ->
        :ets.new(@table, [
          :named_table,
          :public,
          :set,
          read_concurrency: true,
          write_concurrency: true
        ])

      _ ->
        @table
    end
  rescue
    ArgumentError -> @table
  end

  defp ets_check(did, now, minute_cap, hour_cap) do
    ensure_table()
    stamps = ets_stamps(did, now)
    minute = Enum.filter(stamps, &(&1 > now - @minute_ms))

    cond do
      length(stamps) >= hour_cap ->
        hour_retry = Enum.min(stamps) + @hour_ms - now

        if length(minute) >= minute_cap do
          {:hour, max(hour_retry, Enum.min(minute) + @minute_ms - now)}
        else
          {:hour, hour_retry}
        end

      length(minute) >= minute_cap ->
        {:minute, Enum.min(minute) + @minute_ms - now}

      true ->
        :ok
    end
  end

  defp ets_record(did, now) do
    ensure_table()
    stamps = [now | ets_stamps(did, now)] |> Enum.take(5_000)
    :ets.insert(@table, {did, stamps})
    :ok
  end

  # Timestamps still inside the hour window.
  defp ets_stamps(did, now) do
    case :ets.lookup(@table, did) do
      [{^did, stamps}] -> Enum.filter(stamps, &(&1 > now - @hour_ms))
      [] -> []
    end
  end

  @doc "Drop ETS entries with no insert in the last hour."
  def sweep do
    ensure_table()
    cutoff = now_ms() - @hour_ms
    :ets.select_delete(@table, [{{:_, :"$1"}, [{:"=<", {:hd, :"$1"}, cutoff}], [true]}])
    :ok
  rescue
    _ -> :ok
  end

  @doc "Clear ETS window state (tests)."
  def reset do
    ensure_table()
    :ets.delete_all_objects(@table)
    :ok
  end
end
