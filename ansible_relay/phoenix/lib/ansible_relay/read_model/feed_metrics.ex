defmodule AnsibleRelay.ReadModel.FeedMetrics do
  @moduledoc "Request-local synchronous Repo costs. Never label with reader or query data."
  alias AnsibleRelay.Metrics

  def attach do
    :telemetry.attach(__MODULE__, [:ansible_relay, :repo, :query], &__MODULE__.query/4, nil)
  end

  def query(_, measurements, meta, _) do
    case Process.get(__MODULE__) do
      nil ->
        :ok

      {n, writes, wait, db} ->
        write =
          case meta.result do
            {:ok, %{command: command}} when command in [:insert, :update, :delete, :merge] -> 1
            _ -> 0
          end

        Process.put(
          __MODULE__,
          {n + 1, writes + write, wait + (measurements[:queue_time] || 0),
           db + (measurements[:query_time] || 0)}
        )
    end
  end

  def measure(endpoint, fun) do
    start = System.monotonic_time()
    Process.put(__MODULE__, {0, 0, 0, 0})

    try do
      fun.()
    after
      {n, writes, wait, db} = Process.delete(__MODULE__)
      duration = System.monotonic_time() - start
      labels = %{endpoint: endpoint}
      Metrics.inc("elix_feed_sql_total", labels, n)
      Metrics.inc("elix_feed_writes_total", labels, writes)
      Metrics.observe("elix_feed_queue_seconds", labels, seconds(wait))
      Metrics.observe("elix_feed_db_seconds", labels, seconds(db))
      Metrics.observe("elix_feed_request_seconds", labels, seconds(duration))

      :telemetry.execute(
        [:ansible_relay, :feed, :stop],
        %{sql: n, writes: writes, queue: wait, db: db, duration: duration},
        labels
      )
    end
  end

  defp seconds(value), do: value / System.convert_time_unit(1, :second, :native)
end
