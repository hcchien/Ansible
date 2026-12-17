defmodule AnsibleRelay.ClientIntegrity.ChallengeStore do
  @moduledoc """
  Single-use, short-lived cryptographic challenge store for P0 client integrity
  gates (`ios_app_attest`, `android_play_integrity`, `web_recaptcha`).

  Each challenge is bound to a specific `(platform, action)` pair, expires after
  5 minutes by default, and is atomically consumed on first verification attempt
  to prevent replay attacks.
  """

  use GenServer

  @valid_platforms ~w(ios_app_attest android_play_integrity web_recaptcha)
  @valid_actions ~w(auth_register auth_login bind_phone verify_document create_board community_exchange legacy_claim)
  @default_ttl_seconds 300
  @default_sweep_interval_ms 60_000
  @consumed_retention_seconds 300

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  def valid_platforms, do: @valid_platforms
  def valid_actions, do: @valid_actions

  @doc "Issue a single-use integrity challenge bound to `platform` and `action`."
  def issue(platform, action, opts \\ []) do
    GenServer.call(__MODULE__, {:issue, platform, action, opts})
  end

  @doc "Atomically validate and consume a challenge for `(platform, action)`."
  def consume(challenge_id, platform, action) do
    GenServer.call(__MODULE__, {:consume, challenge_id, platform, action})
  end

  @doc "Reset all challenges (test helper)."
  def reset do
    GenServer.call(__MODULE__, :reset)
  end

  @impl true
  def init(_opts) do
    schedule_sweep()
    {:ok, %{challenges: %{}}}
  end

  @impl true
  def handle_call(:reset, _from, _state) do
    {:reply, :ok, %{challenges: %{}}}
  end

  def handle_call({:issue, platform, action, opts}, _from, state) do
    cond do
      platform not in @valid_platforms ->
        {:reply,
         {:error, "unsupported_integrity_platform", "Unsupported client integrity platform."},
         state}

      action not in @valid_actions ->
        {:reply, {:error, "unsupported_integrity_action", "Unsupported client integrity action."},
         state}

      true ->
        now = DateTime.utc_now()
        ttl = Keyword.get(opts, :ttl_seconds, default_ttl_seconds())
        challenge_id = "ic_" <> random_token(18)
        nonce = random_token(32)

        entry = %{
          challenge_id: challenge_id,
          nonce: nonce,
          platform: platform,
          action: action,
          status: :pending,
          created_at: now,
          expires_at: DateTime.add(now, ttl, :second),
          consumed_at: nil
        }

        state = put_in(state, [:challenges, challenge_id], entry)
        {:reply, {:ok, entry}, state}
    end
  end

  def handle_call({:consume, challenge_id, platform, action}, _from, state) do
    now = DateTime.utc_now()

    case Map.get(state.challenges, challenge_id) do
      nil ->
        {:reply, {:error, "integrity_challenge_invalid", "Unknown integrity challenge."}, state}

      %{status: :consumed} ->
        {:reply,
         {:error, "integrity_challenge_replayed", "Integrity challenge was already used."}, state}

      entry ->
        cond do
          DateTime.compare(now, entry.expires_at) != :lt ->
            expired = %{entry | status: :expired}
            state = put_in(state, [:challenges, challenge_id], expired)

            {:reply, {:error, "integrity_challenge_expired", "Integrity challenge has expired."},
             state}

          entry.platform != platform ->
            {:reply,
             {:error, "integrity_challenge_platform_mismatch",
              "Challenge platform does not match proof platform."}, state}

          entry.action != action ->
            {:reply,
             {:error, "integrity_challenge_action_mismatch",
              "Challenge action does not match requested action."}, state}

          true ->
            consumed = %{entry | status: :consumed, consumed_at: now}
            state = put_in(state, [:challenges, challenge_id], consumed)
            {:reply, {:ok, consumed}, state}
        end
    end
  end

  @impl true
  def handle_info(:sweep, state) do
    now = DateTime.utc_now()
    cutoff = DateTime.add(now, -@consumed_retention_seconds, :second)

    challenges =
      state.challenges
      |> Enum.reject(fn {_id, entry} ->
        prunable?(entry, now, cutoff)
      end)
      |> Map.new()

    schedule_sweep()
    {:noreply, %{state | challenges: challenges}}
  end

  defp prunable?(%{status: :consumed, consumed_at: %DateTime{} = dt}, _now, cutoff) do
    DateTime.compare(dt, cutoff) == :lt
  end

  defp prunable?(%{expires_at: %DateTime{} = exp}, _now, cutoff) do
    DateTime.compare(exp, cutoff) == :lt
  end

  defp prunable?(_, _, _), do: true

  defp schedule_sweep do
    Process.send_after(self(), :sweep, @default_sweep_interval_ms)
  end

  defp default_ttl_seconds do
    Application.get_env(:ansible_relay, :client_integrity, [])
    |> Keyword.get(:challenge_ttl_seconds, @default_ttl_seconds)
  end

  defp random_token(bytes) do
    bytes
    |> :crypto.strong_rand_bytes()
    |> Base.url_encode64(padding: false)
  end
end
