defmodule AnsibleRelay.AbuseDetector do
  @moduledoc """
  Token Bucket based abuse detector for relay ingestion.

  The detector tracks rate limits by subject type (`:did` or `:peer`) and
  returns reason-coded decisions without logging raw DID/IP pairings.

  State lives in a public ETS table owned by this GenServer; `check/2` and
  `suspended?/2` run directly in the caller process (no `GenServer.call`), so
  rate-limit checks for different subjects run fully in parallel rather than
  serializing through one mailbox. Concurrent checks for the *same* subject may
  race slightly (admit a token or two extra at the boundary); that is acceptable
  for a best-effort, time-bound abuse limiter and never blocks distinct subjects.
  """

  use GenServer
  require Logger

  @app :ansible_relay
  @table :ansible_relay_abuse_detector

  @type subject_type :: :did | :peer
  @type decision :: :ok | {:error, :rate_limited, map()}

  # --- Public API ---

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc "Check and consume one DID-level Op token."
  @spec check_did(String.t()) :: decision()
  def check_did(did), do: check(:did, did)

  @doc "Check and consume one peer-level invalid-message token."
  @spec check_peer(String.t()) :: decision()
  def check_peer(peer_id), do: check(:peer, peer_id)

  @doc """
  Check and consume one token for an ordinary hosted post/comment write
  (`thread`, `post`, `comment`), using the bucket policy of the author's
  effective trust tier (0 = Lv.0, 1 = Lv.1, 2 = Lv.2).

  Tier-specific limits apply to local ETS only. A configured external adapter
  keeps the existing shared DID policy and check/3 interface.

  By default, Lv.1 delegates to `check_did/1`, so it shares the existing per-DID bucket
  with every other DID-limited write and keeps exactly the current behaviour.
  Other tiers use a separate per-DID content bucket (`{:content, did}`) with
  the tier's configured capacity/refill, so a looser Lv.2 tier is not capped
  by the shared DID bucket. The tier is part of the stored bucket state; when
  an account's tier changes, the content bucket restarts full.
  """
  @spec check_content(String.t(), integer() | nil) :: decision()
  def check_content(did, trust_tier) when is_binary(did) do
    tier = content_tier(trust_tier)

    if Application.get_env(@app, :abuse_limiter_adapter) != nil or
         (tier == 1 and not content_tier_override?(1)) do
      check_did(did)
    else
      decision = ets_content_check(did, tier, content_policy(tier))
      maybe_log_limit(decision, :did, did)
      decision
    end
  end

  @doc "Effective trust tier bucket: 0, 1 or 2 (unknown values fall back to 0)."
  def content_tier(tier) when tier in [0, 1, 2], do: tier
  def content_tier(_), do: 0

  @doc "Resolved bucket policy for ordinary post/comment writes at `tier`."
  def content_policy(tier) do
    tier = content_tier(tier)
    base = policy(:did)
    cfg = Application.get_env(@app, :content_rate_limits, %{})
    tier_cfg = Map.get(cfg, tier, Map.get(cfg, Integer.to_string(tier), %{})) || %{}
    defaults = default_content_policy(tier, base)

    %{defaults | capacity: pick(tier_cfg, :capacity, defaults.capacity)}
    |> Map.put(:refill_per_second, pick(tier_cfg, :refill_per_second, defaults.refill_per_second))
    |> Map.put(:suspension_ms, pick(tier_cfg, :suspension_ms, defaults.suspension_ms))
  end

  defp pick(cfg, key, default) when is_map(cfg) do
    case Map.get(cfg, key) do
      v when is_integer(v) and v > 0 -> v
      v when key == :refill_per_second and is_float(v) and v > 0 -> v
      _ -> default
    end
  end

  defp pick(_, _, default), do: default

  # Lv.0: burst 3, 3/s sustained (vs 5 / 5 per second today).
  # Lv.1: exactly the current DID policy.
  # Lv.2: burst 8, 8/s sustained.
  defp default_content_policy(0, base), do: %{base | capacity: 3, refill_per_second: 3}
  defp default_content_policy(1, base), do: base
  defp default_content_policy(2, base), do: %{base | capacity: 8, refill_per_second: 8}

  defp content_tier_override?(tier) do
    cfg = Application.get_env(@app, :content_rate_limits, %{})
    tier_cfg = Map.get(cfg, tier, Map.get(cfg, Integer.to_string(tier)))
    is_map(tier_cfg) and tier_cfg != %{} and content_policy(tier) != policy(:did)
  end

  defp ets_content_check(did, tier, policy) do
    now = now_ms()
    key = {:content, did}

    case :ets.lookup(@table, key) do
      [{^key, _tokens, _updated, until, ^tier}] when is_integer(until) and until > now ->
        limited(:did, until - now)

      found ->
        {tokens, updated_at} =
          case found do
            [{^key, t, u, _until, ^tier}] -> {t, u}
            _ -> {policy.capacity * 1.0, now}
          end

        available = refill(tokens, updated_at, policy, now)

        if available >= 1.0 do
          :ets.insert(@table, {key, available - 1.0, now, nil, tier})
          :ok
        else
          until = now + policy.suspension_ms
          :ets.insert(@table, {key, 0.0, now, until, tier})
          limited(:did, policy.suspension_ms)
        end
    end
  end

  @doc "Separate per-account bucket for submission lookups; never consumes publishing quota."
  def check_submission_lookup(account_id) when is_binary(account_id) do
    ensure_table()
    now = now_ms()
    key = {:submission_lookup, account_id}
    bucket = %{capacity: 30, refill_per_second: 1}

    tokens =
      case :ets.lookup(@table, key) do
        [{^key, t, updated, _, :lookup}] -> refill(t, updated, bucket, now)
        [] -> bucket.capacity * 1.0
      end

    if tokens >= 1.0 do
      :ets.insert(@table, {key, tokens - 1.0, now, nil, :lookup})
      :ok
    else
      {:error, :rate_limited, 1}
    end
  end

  @doc "Check and consume one token for a subject."
  @spec check(subject_type(), String.t()) :: decision()
  def check(type, subject) when type in [:did, :peer] and is_binary(subject) do
    case Application.get_env(:ansible_relay, :abuse_limiter_adapter) do
      nil ->
        ets_check(type, subject)

      adapter ->
        decision = adapter.check(type, subject, policy(type))
        maybe_log_limit(decision, type, subject)
        decision
    end
  end

  defp ets_check(type, subject) do
    now = now_ms()
    key = {type, subject}
    policy = policy(type)

    decision =
      case :ets.lookup(@table, key) do
        [{^key, _tokens, _updated, until}] when is_integer(until) and until > now ->
          limited(type, until - now)

        found ->
          {tokens, updated_at} =
            case found do
              [{^key, t, u, _until}] -> {t, u}
              [] -> {policy.capacity * 1.0, now}
            end

          available = refill(tokens, updated_at, policy, now)

          if available >= 1.0 do
            :ets.insert(@table, {key, available - 1.0, now, nil})
            :ok
          else
            until = now + policy.suspension_ms
            :ets.insert(@table, {key, 0.0, now, until})
            limited(type, policy.suspension_ms)
          end
      end

    maybe_log_limit(decision, type, subject)
    decision
  end

  @doc "Return whether a subject is currently suspended."
  @spec suspended?(subject_type(), String.t()) :: boolean()
  def suspended?(type, subject) when type in [:did, :peer] and is_binary(subject) do
    now = now_ms()

    case :ets.lookup(@table, {type, subject}) do
      [{_key, _tokens, _updated, until}] when is_integer(until) -> until > now
      _ -> false
    end
  end

  @doc "Clear detector state. Intended for tests and local dev resets."
  def reset do
    ensure_table()
    :ets.delete_all_objects(@table)
    :ok
  end

  # --- GenServer: owns the ETS table; not on the hot path ---

  # An idle bucket becomes indistinguishable from a fresh one once it has fully
  # refilled and its suspension (if any) has elapsed, so it can be dropped to
  # bound table size. Swept periodically; the timer is the only reason this
  # GenServer holds state beyond owning the table.
  @default_sweep_interval_ms 600_000

  @impl true
  def init(_opts) do
    ensure_table()
    schedule_sweep()
    {:ok, %{}}
  end

  @impl true
  def handle_info(:sweep, state) do
    sweep_idle()
    schedule_sweep()
    {:noreply, state}
  end

  @doc false
  def sweep_now do
    sweep_idle()
  end

  defp schedule_sweep do
    interval = Application.get_env(@app, :abuse_detector_sweep_ms, @default_sweep_interval_ms)
    Process.send_after(self(), :sweep, interval)
  end

  # Remove buckets that are idle: not currently suspended and last touched long
  # enough ago that they would refill to full capacity anyway. Dropping them is
  # observationally equivalent to a fresh bucket.
  defp sweep_idle do
    ensure_table()
    now = now_ms()

    :ets.foldl(
      fn entry, acc ->
        {tokens, updated_at, until, policy} =
          case entry do
            {{:submission_lookup, _}, tokens, updated, until, :lookup} ->
              {tokens, updated, until, %{capacity: 30, refill_per_second: 1, suspension_ms: 0}}

            {{:content, _}, tokens, updated, until, tier} ->
              {tokens, updated, until, content_policy(tier)}

            {{type, _}, tokens, updated, until} ->
              {tokens, updated, until, policy(type)}
          end

        suspended? = is_integer(until) and until > now
        full? = refill(tokens, updated_at, policy, now) >= policy.capacity * 1.0

        if not suspended? and full? do
          :ets.delete_object(@table, entry)
        end

        acc
      end,
      :ok,
      @table
    )

    :ok
  rescue
    ArgumentError -> :ok
  end

  defp ensure_table do
    case :ets.whereis(@table) do
      :undefined ->
        :ets.new(@table, [
          :named_table,
          :public,
          :set,
          read_concurrency: true,
          write_concurrency: true
        ])

      _tid ->
        @table
    end
  rescue
    ArgumentError -> @table
  end

  # --- Token bucket math ---

  defp refill(tokens, updated_at, policy, now) do
    elapsed_ms = max(now - updated_at, 0)
    refill = elapsed_ms / 1_000 * policy.refill_per_second
    min(policy.capacity * 1.0, tokens + refill)
  end

  defp policy(type) do
    cfg = Application.get_env(@app, :abuse_detector, %{})
    type_cfg = Map.get(cfg, type, %{})

    %{
      capacity: Map.get(type_cfg, :capacity, default_capacity(type)),
      refill_per_second: Map.get(type_cfg, :refill_per_second, default_capacity(type)),
      suspension_ms: Map.get(type_cfg, :suspension_ms, 60_000)
    }
  end

  defp default_capacity(:did), do: 5
  defp default_capacity(:peer), do: 20

  defp limited(:did, retry_after_ms) do
    {:error, :rate_limited,
     %{
       subject_type: "did",
       reason: "did_rate_limited",
       retry_after_ms: retry_after_ms
     }}
  end

  defp limited(:peer, retry_after_ms) do
    {:error, :rate_limited,
     %{
       subject_type: "peer",
       reason: "peer_rate_limited",
       retry_after_ms: retry_after_ms
     }}
  end

  defp maybe_log_limit({:error, :rate_limited, detail}, type, subject) do
    Logger.warning(
      "abuse_detector rate_limited subject_type=#{type} subject_hash=#{subject_hash(subject)} reason=#{detail.reason}"
    )
  end

  defp maybe_log_limit(:ok, _type, _subject), do: :ok

  defp subject_hash(subject) do
    :crypto.hash(:sha256, subject)
    |> Base.encode16(case: :lower)
    |> binary_part(0, 16)
  end

  defp now_ms do
    System.monotonic_time(:millisecond)
  end
end
