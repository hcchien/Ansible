Application.load(:ansible_relay)
{:ok, result, _} = Ecto.Migrator.with_repo(AnsibleRelay.Repo, fn repo ->
  [[database]] = repo.query!("SELECT current_database()", []).rows
  unless database == "ansible_relay_prod", do: raise("Unexpected database")
  pending = for {:down, version, _} <- Ecto.Migrator.migrations(repo), do: version
  unless Enum.all?(pending, &(&1 == 20261212000001)), do: raise("Unexpected pending migrations: #{inspect(pending)}")
  IO.puts("ELIX_SUBSCRIPTIONS_PENDING #{inspect(pending)}")
  Ecto.Migrator.run(repo, :up, all: true)
  [[true]] = repo.query!("SELECT EXISTS(SELECT 1 FROM schema_migrations WHERE version=20261212000001)", []).rows
  constraints = repo.query!("SELECT contype::text FROM pg_constraint WHERE conrelid='hosted_board_subscriptions'::regclass AND contype IN ('f','p') ORDER BY contype", []).rows |> List.flatten()
  unless constraints == ["f", "f", "p"], do: raise("Unexpected subscription constraints")
  [[2]] = repo.query!("SELECT count(*) FROM pg_attribute WHERE attrelid='hosted_board_subscriptions'::regclass AND attname IN ('account_id','board_id') AND attnotnull", []).rows
  foreign_keys = repo.query!("SELECT confrelid::regclass::text, confdeltype::text FROM pg_constraint WHERE conrelid='hosted_board_subscriptions'::regclass AND contype='f' ORDER BY confrelid::regclass::text", []).rows
  unless foreign_keys == [["forum_host_boards", "c"], ["hosted_accounts", "c"]], do: raise("Unexpected subscription foreign keys")
  [["PRIMARY KEY (account_id, board_id)"]] = repo.query!("SELECT pg_get_constraintdef(oid) FROM pg_constraint WHERE conrelid='hosted_board_subscriptions'::regclass AND contype='p'", []).rows
  [[true]] = repo.query!("SELECT indisvalid FROM pg_index WHERE indexrelid='hosted_board_subscriptions_board_id_index'::regclass", []).rows
  [[count]] = repo.query!("SELECT count(*) FROM hosted_board_subscriptions", []).rows
  %{database: database, migration: 20261212000001, constraints: constraints, subscription_count: count}
end)
IO.puts("ELIX_SUBSCRIPTIONS_MIGRATED " <> Jason.encode!(result))
