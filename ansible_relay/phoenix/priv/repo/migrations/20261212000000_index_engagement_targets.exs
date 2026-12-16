defmodule AnsibleRelay.Repo.Migrations.IndexEngagementTargets do
  use Ecto.Migration
  @disable_ddl_transaction true
  @disable_migration_lock true

  def change do
    for {name, field} <- [
          {"hosted_contents_public_target_idx", "targetId"},
          {"hosted_contents_public_parent_idx", "parentPostId"},
          {"hosted_contents_public_parent_snake_idx", "parent_post_id"}
        ] do
      execute(
        """
        CREATE INDEX CONCURRENTLY IF NOT EXISTS #{name}
        ON hosted_contents ((payload->>'#{field}'))
        WHERE deleted = false AND sig_verified = true AND visibility = 'public'
          AND entity_type IN ('post', 'comment', 'reaction')
        """,
        "DROP INDEX CONCURRENTLY IF EXISTS #{name}"
      )
    end
  end
end
