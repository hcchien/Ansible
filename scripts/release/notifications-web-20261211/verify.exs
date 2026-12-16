Application.load(:ansible_relay)
Logger.configure(level: :warning)
did = "did:elix:zr7ou5q4zw5jhhuvglya64bf5vtoyxbjkvrnhmxn3catxebwtxmwa"
{:ok, {:ok, summary}, _} = Ecto.Migrator.with_repo(AnsibleRelay.Repo, fn repo ->
  {:ok, _cache} = AnsibleRelay.IdentityCache.start_link()
  {:ok, _accounts} = AnsibleRelay.DidAccountCache.start_link()
  repo.transaction(fn ->
    repo.query!("SET TRANSACTION READ ONLY")
    [[database]] = repo.query!("SELECT current_database()").rows
    if database != "ansible_relay_prod", do: raise("Unexpected database")
    {:ok, page} = AnsibleRelay.AccountNotifications.list(did)
    if length(page.source_dids) != 2, do: raise("Missing account mapping sources")
    ids = Enum.map(page.items, & &1.id)
    if length(ids) != length(Enum.uniq(ids)), do: raise("Duplicate notification IDs")
    if Enum.any?(page.items, &(&1.actorDid == did)), do: raise("Self notification")
    cursor_ok = if page.next_cursor do
      {:ok, next} = AnsibleRelay.AccountNotifications.list(did, %{"cursor" => page.next_cursor})
      Enum.all?(next.items, &(&1.id not in ids))
    else
      true
    end
    if not cursor_ok, do: raise("Cursor repeats prior page")
    %{database: database, mapping_sources: length(page.source_dids),
      notifications: length(page.items), types: Enum.frequencies_by(page.items, & &1.type),
      has_more: page.has_more, cursor_ok: cursor_ok, read_only: true}
  end)
end)
IO.puts("ELIX_NOTIFICATION_VERIFY " <> Jason.encode!(summary))
