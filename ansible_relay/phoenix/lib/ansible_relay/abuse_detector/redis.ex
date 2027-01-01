defmodule AnsibleRelay.AbuseDetector.Redis do
  @moduledoc """
  Shared cross-instance abuse limiter backed by Redis (fixed-window INCR), so
  rate limits are accurate when multiple relay instances sit behind a load
  balancer (the in-process ETS limiter only counts per instance). Enabled when
  `REDIS_URL` is set; the connection is named `:relay_redis`. Fails open (a Redis
  outage degrades to no limiting rather than blocking traffic).
  """

  @conn :relay_redis

  @spec check(:did | :peer, String.t(), map()) ::
          :ok | {:error, :rate_limited, map()}
  def check(type, subject, policy) do
    window_ms = max(div(policy.capacity * 1000, max(policy.refill_per_second, 1)), 1_000)
    key = "rl:#{type}:#{subject}"

    case Redix.command(@conn, ["INCR", key]) do
      {:ok, 1} ->
        _ = Redix.command(@conn, ["PEXPIRE", key, Integer.to_string(window_ms)])
        :ok

      {:ok, count} when is_integer(count) and count > 0 ->
        if count > policy.capacity do
          {:error, :rate_limited,
           %{
             subject_type: Atom.to_string(type),
             reason: "#{type}_rate_limited",
             retry_after_ms: window_ms
           }}
        else
          :ok
        end

      _ ->
        :ok
    end
  rescue
    _ -> :ok
  end

  # --- B2b long-window caps (sliding-window log in a sorted set) ---

  @window_check_script """
  local key = KEYS[1]
  local now = tonumber(ARGV[1])
  local minute_ms = 60000
  local hour_ms = 3600000
  local minute_cap = tonumber(ARGV[2])
  local hour_cap = tonumber(ARGV[3])
  redis.call('ZREMRANGEBYSCORE', key, '-inf', now - hour_ms)
  local hour_count = redis.call('ZCARD', key)
  local minute_count = redis.call('ZCOUNT', key, '(' .. (now - minute_ms), '+inf')
  local function oldest_retry(after, span)
    local r = redis.call('ZRANGEBYSCORE', key, '(' .. after, '+inf', 'WITHSCORES', 'LIMIT', 0, 1)
    if r[2] then return tonumber(r[2]) + span - now else return span end
  end
  if hour_count >= hour_cap then
    local retry = oldest_retry(now - hour_ms, hour_ms)
    if minute_count >= minute_cap then
      retry = math.max(retry, oldest_retry(now - minute_ms, minute_ms))
    end
    return {'hour', tostring(math.ceil(retry))}
  elseif minute_count >= minute_cap then
    return {'minute', tostring(math.ceil(oldest_retry(now - minute_ms, minute_ms)))}
  end
  return {'ok', '0'}
  """

  @doc "B2b: inspect minute/hour windows. :ok | {:minute | :hour, retry_ms}. Fails open."
  def window_check(did, now, minute_cap, hour_cap) do
    case Redix.command(@conn, [
           "EVAL",
           @window_check_script,
           "1",
           window_key(did),
           Integer.to_string(now),
           Integer.to_string(minute_cap),
           Integer.to_string(hour_cap)
         ]) do
      {:ok, ["hour", retry]} -> {:hour, String.to_integer(retry)}
      {:ok, ["minute", retry]} -> {:minute, String.to_integer(retry)}
      _ -> :ok
    end
  rescue
    _ -> :ok
  end

  @doc "B2b: record an admitted insert. Fails open."
  def window_record(did, now) do
    key = window_key(did)

    member =
      Integer.to_string(now) <>
        "-" <> Integer.to_string(:erlang.unique_integer([:positive, :monotonic]))

    _ =
      Redix.pipeline(@conn, [
        ["ZADD", key, Integer.to_string(now), member],
        ["PEXPIRE", key, "3600000"]
      ])

    :ok
  rescue
    _ -> :ok
  end

  defp window_key(did), do: "rl:contentwin:" <> did
end
