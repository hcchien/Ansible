defmodule AnsibleRelay.TasteReads do
  @moduledoc """
  Batch simultaneous anonymous candidate reads for one board and domain.
  Close the batch before reading the database. Later readers must never
  receive a snapshot from before a withdrawal. No response cache or polling.
  """
  use GenServer

  @unavailable {503, ~s({"code":"unavailable"})}
  def start_link(_), do: GenServer.start_link(__MODULE__, %{}, name: __MODULE__)

  def read(id, domain) do
    GenServer.call(__MODULE__, {id, domain}, 10_000)
  catch
    :exit, _ -> @unavailable
  end

  @impl true
  def init(state), do: {:ok, state}

  @impl true
  def handle_call(key, from, state) do
    unless Map.has_key?(state, key), do: Process.send_after(self(), {:read, key}, 1)
    {:noreply, Map.update(state, key, [from], &[from | &1])}
  end

  @impl true
  def handle_info({:read, {id, domain} = key}, state) do
    {readers, state} = Map.pop!(state, key)

    task =
      Task.Supervisor.async_nolink(AnsibleRelay.TasteReadSupervisor, fn ->
        AnsibleRelay.Taste.candidates(id, domain)
      end)

    {:noreply, Map.put(state, task.ref, readers)}
  end

  def handle_info({ref, result}, state) when is_reference(ref) do
    Process.demonitor(ref, [:flush])
    finish(ref, result, state)
  end

  def handle_info({:DOWN, ref, :process, _, _}, state), do: finish(ref, @unavailable, state)

  defp finish(ref, result, state) do
    {readers, state} = Map.pop!(state, ref)
    Enum.each(readers, &GenServer.reply(&1, result))
    {:noreply, state}
  end
end
