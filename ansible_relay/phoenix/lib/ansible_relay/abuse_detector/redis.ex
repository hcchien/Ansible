defmodule AnsibleRelay.AbuseDetector.Redis do
  @moduledoc """
  Shared cross-instance abuse limiter backed by Redis (token buckets for DIDs,
  fixed-window INCR for peers), so
  rate limits are accurate when multiple relay instances sit behind a load
  balancer (the in-process ETS limiter only counts per instance). Enabled when
  `REDIS_URL` is set; the connection is named `:relay_redis`. Fails open (a Redis
  outage degrades to no limiting rather than blocking traffic).
  """

  @conn :relay_redis

  @spec check(:did | :peer, String.t(), map()) ::
          :ok | {:error, :rate_limited, map()}
  # Shared DID bucket: Lv.1 content writes, deletes, reactions and other
  # DID-limited writes all consume from the same token bucket.
  def check(:did, subject, policy) do
    bucket("rl:burst:did:{#{subject}}", "did", policy)
  end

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

  # Token bucket with suspension, matching the local ETS limiter semantics.
  @bucket_script """
  local now
  if ARGV[1] ~= '' then
    now = tonumber(ARGV[1])
  else
    local t = redis.call('TIME')
    now = tonumber(t[1]) * 1000 + math.floor(tonumber(t[2]) / 1000)
  end
  local capacity = tonumber(ARGV[2])
  local refill = tonumber(ARGV[3])
  local suspension = tonumber(ARGV[4])
  local tier = ARGV[5]

  local state = redis.call('HMGET', KEYS[1], 'tokens', 'updated', 'until', 'tier')
  local tokens = capacity
  local updated = now
  local until_ms = 0

  if state[1] and state[4] == tier then
    tokens = tonumber(state[1])
    updated = tonumber(state[2])
    until_ms = tonumber(state[3]) or 0
  end

  if until_ms > now then
    return until_ms - now
  end

  local available = math.min(capacity, tokens + math.max(now - updated, 0) / 1000 * refill)
  local result = 0
  local new_until = 0
  if available >= 1 then
    available = available - 1
  else
    available = 0
    new_until = now + suspension
    result = suspension
  end

  redis.call('HSET', KEYS[1], 'tokens', string.format('%.17g', available),
    'updated', string.format('%.0f', now), 'until', string.format('%.0f', new_until), 'tier', tier)

  local ttl = suspension
  if refill > 0 then
    ttl = ttl + math.ceil(capacity / refill * 1000)
  else
    ttl = ttl + 86400000
  end
  redis.call('PEXPIRE', KEYS[1], math.max(ttl, 1))
  return result
  """

  @doc """
  Per-tier token bucket for ordinary post/comment writes. A changed tier
  restarts the bucket, as in ETS. One atomic Lua script per check.
  """
  def check_content(did, tier, policy) do
    bucket("rl:burst:content:{#{did}}", Integer.to_string(tier), policy)
  end

  defp bucket(key, tier, policy) do
    now =
      case Application.get_env(:ansible_relay, :abuse_detector_clock) do
        fun when is_function(fun, 0) -> Integer.to_string(fun.())
        _ -> ""
      end

    case Redix.command(@conn, [
           "EVAL",
           @bucket_script,
           "1",
           key,
           now,
           to_string(policy.capacity),
           to_string(policy.refill_per_second),
           to_string(policy.suspension_ms),
           tier
         ]) do
      {:ok, retry} when is_integer(retry) and retry > 0 ->
        {:error, :rate_limited,
         %{subject_type: "did", reason: "did_rate_limited", retry_after_ms: retry}}

      _ ->
        :ok
    end
  rescue
    _ -> :ok
  catch
    :exit, _ -> :ok
  end
end
