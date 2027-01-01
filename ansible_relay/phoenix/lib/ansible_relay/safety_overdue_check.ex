defmodule AnsibleRelay.SafetyOverdueCheck do
  @moduledoc """
  Supervised hourly check for overdue platform safety cases and board reports.

  Runs shortly after startup and then every interval plus optional jitter.
  The alert contains only aggregate counts. Errors never stop this process.
  """
  use GenServer
  require Logger

  @defaults [enabled: true, interval_ms: 3_600_000, jitter_ms: 0]
  @max_timer 4_294_967_295

  def start_link(opts \\ []) do
    case Keyword.get(opts, :name, __MODULE__) do
      nil -> GenServer.start_link(__MODULE__, opts)
      name -> GenServer.start_link(__MODULE__, opts, name: name)
    end
  end

  @doc false
  def settings(overrides \\ []) do
    @defaults
    |> Keyword.merge(Application.get_env(:ansible_relay, :safety_overdue_check, []))
    |> Keyword.merge(Keyword.take(overrides, [:enabled, :interval_ms, :jitter_ms]))
  end

  @doc "Runs one protected check synchronously. Mainly for tests."
  def run_now(server \\ __MODULE__), do: GenServer.call(server, :run_now)

  @impl true
  def init(opts) do
    state = %{
      overrides: opts,
      clock: Keyword.get(opts, :clock, &DateTime.utc_now/0),
      check: Keyword.get(opts, :check, &AnsibleRelay.SafetyQueue.check_all_overdue/1),
      timer: Keyword.get(opts, :timer, &Process.send_after/3),
      random: Keyword.get(opts, :random, &:rand.uniform/1)
    }

    {:ok, schedule(state, :initial)}
  end

  @impl true
  def handle_call(:run_now, _from, state), do: {:reply, safe_run(state), state}

  @impl true
  def handle_info(:tick, state) do
    safe_run(state)
    {:noreply, schedule(state, :interval)}
  end

  def handle_info(_message, state), do: {:noreply, state}

  defp safe_run(state) do
    config = settings(state.overrides)

    if config[:enabled] == true and valid?(config) do
      state.check.(state.clock.())
    else
      :disabled
    end
  rescue
    _error -> failure("error")
  catch
    kind, _reason -> failure(Atom.to_string(kind))
  end

  defp failure(kind) do
    Logger.warning("ELIX_SAFETY_OVERDUE_CHECK_FAILED kind=" <> kind)
    {:error, :check_failed}
  end

  defp valid?(config) do
    interval = config[:interval_ms]
    jitter = config[:jitter_ms]

    is_boolean(config[:enabled]) and is_integer(interval) and interval > 0 and
      is_integer(jitter) and jitter >= 0 and interval + jitter <= @max_timer
  end

  defp schedule(state, phase) do
    config = settings(state.overrides)

    cond do
      config[:enabled] == false ->
        state

      not valid?(config) ->
        Logger.warning("ELIX_SAFETY_OVERDUE_CHECK_FAILED kind=invalid_config")
        state

      true ->
        jitter = config[:jitter_ms]
        extra = if jitter == 0, do: 0, else: state.random.(jitter + 1) - 1
        # First check runs right after startup; it is asynchronous so booting
        # the application never waits for the database.
        base = if phase == :initial, do: 1, else: config[:interval_ms]
        state.timer.(self(), :tick, min(base + extra, @max_timer))
        state
    end
  rescue
    _ ->
      Logger.warning("ELIX_SAFETY_OVERDUE_CHECK_FAILED kind=schedule")
      state
  catch
    _, _ ->
      Logger.warning("ELIX_SAFETY_OVERDUE_CHECK_FAILED kind=schedule")
      state
  end
end
