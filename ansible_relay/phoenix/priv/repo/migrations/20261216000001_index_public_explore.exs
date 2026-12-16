defmodule AnsibleRelay.Repo.Migrations.IndexPublicExplore do
  use Ecto.Migration
  @disable_ddl_transaction true
  @disable_migration_lock true

  def change do
    for {name, columns} <- [
          {"hosted_contents_explore_recent_idx", "sequence DESC"},
          {"hosted_contents_explore_weighted_idx", "trust_tier DESC, sequence DESC"}
        ] do
      execute(
        """
        CREATE INDEX CONCURRENTLY IF NOT EXISTS #{name}
        ON hosted_contents (#{columns})
        WHERE NOT deleted AND sig_verified
          AND entity_type IN ('thread', 'post', 'murmur', 'note')
          AND visibility IN ('public', 'unlisted')
        """,
        "DROP INDEX CONCURRENTLY IF EXISTS #{name}"
      )
    end
  end
end
