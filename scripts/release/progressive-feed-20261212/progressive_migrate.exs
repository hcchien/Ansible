Application.load(:ansible_relay)
{:ok, result, _} = Ecto.Migrator.with_repo(AnsibleRelay.Repo, fn repo ->
  pending = for {:down, version, _} <- Ecto.Migrator.migrations(repo), do: version
  unless Enum.all?(pending, &(&1 == 20261212000000)), do: raise("Unexpected pending migrations: #{inspect(pending)}")
  IO.puts("ELIX_PROGRESSIVE_PENDING #{inspect(pending)}")
  Ecto.Migrator.run(repo, :up, all: true)
  names = ~w(hosted_contents_public_target_idx hosted_contents_public_parent_idx hosted_contents_public_parent_snake_idx)
  result = repo.query!("SELECT c.relname, i.indisvalid FROM pg_index i JOIN pg_class c ON c.oid=i.indexrelid WHERE c.relname=ANY($1) ORDER BY c.relname", [names])
  unless length(result.rows) == 3 and Enum.all?(result.rows, fn [_, valid] -> valid end), do: raise("Engagement indexes are not valid")
  %{indexes: result.rows, migration: 20261212000000}
end)
IO.puts("ELIX_PROGRESSIVE_MIGRATED " <> Jason.encode!(result))
