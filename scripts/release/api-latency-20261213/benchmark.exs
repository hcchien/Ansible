# Read-only production workload, emitting timings/counts only, never bodies.
Application.load(:ansible_relay)
Logger.configure(level: :warning)
for table <- [:verified_did_cache, :did_account_cache, :handle_index, :nostr_binding_cache] do
  :ets.new(table, [:set, :public, :named_table])
end
repo = AnsibleRelay.Repo
{:ok, _, _} = Ecto.Migrator.with_repo(repo, fn _ ->
  {:ok, samples} = repo.transaction(fn ->
    repo.query!("SET TRANSACTION READ ONLY")
    repo.query!("SET LOCAL statement_timeout = '90s'")
    parent = self()
    handler = "notification-benchmark"
    :telemetry.attach(handler, [:ansible_relay, :repo, :query], fn _, _, _, _ -> send(parent, :query) end, nil)
    collect = fn collect, n -> receive do :query -> collect.(collect, n + 1) after 0 -> n end end
    try do
      for _ <- 1..3 do
        {us, {:ok, page}} = :timer.tc(fn -> AnsibleRelay.AccountNotifications.list(System.fetch_env!("ELIX_BENCHMARK_DID")) end)
        %{microseconds: us, queries: collect.(collect, 0), items: length(page.items)}
      end
    after
      :telemetry.detach(handler)
    end
  end, timeout: 180_000)
  IO.puts("ELIX_NOTIFICATION_BENCHMARK " <> Jason.encode!(samples))
end)
