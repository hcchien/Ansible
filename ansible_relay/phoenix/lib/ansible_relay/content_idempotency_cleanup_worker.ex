defmodule AnsibleRelay.ContentIdempotencyCleanupWorker do
  @moduledoc """
  Periodically deletes expired `content_idempotency_keys` rows (72h TTL).
  Uses `FOR UPDATE SKIP LOCKED` batches and never takes account locks.
  Interval: `:content_idempotency_cleanup_interval_ms` (default 1 hour).
  """
  use GenServer
  require Logger

  alias AnsibleRelay.ContentIdempotency

  @default_interval_ms 60 * 60 * 1000

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "Runs one cleanup synchronously (tests / manual operation)."
  def run_now, do: GenServer.call(__MODULE__, :run_now, 60_000)

  @impl true
  def init(_opts) do
    schedule(60_000)
    {:ok, %{}}
  end

  @impl true
  def handle_info(:cleanup, state) do
    run()
    schedule(interval())
    {:noreply, state}
  end

  @impl true
  def handle_call(:run_now, _from, state), do: {:reply, run(), state}

  defp run do
    deleted = ContentIdempotency.cleanup()
    if deleted > 0, do: Logger.info("content idempotency cleanup deleted=#{deleted}")
    {:ok, deleted}
  rescue
    error ->
      Logger.warning("content idempotency cleanup failed: #{inspect(error.__struct__)}")
      {:error, :cleanup_failed}
  catch
    :exit, _ -> {:error, :cleanup_failed}
  end

  defp schedule(ms), do: Process.send_after(self(), :cleanup, ms)

  defp interval,
    do:
      Application.get_env(
        :ansible_relay,
        :content_idempotency_cleanup_interval_ms,
        @default_interval_ms
      )
end
