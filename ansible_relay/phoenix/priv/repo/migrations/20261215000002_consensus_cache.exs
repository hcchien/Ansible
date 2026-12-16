defmodule AnsibleRelay.Repo.Migrations.ConsensusCache do
  use Ecto.Migration

  def up do
    create table(:consensus_cache, primary_key: false) do
      add(:topic, references(:consensus_topics, type: :string, on_delete: :delete_all),
        primary_key: true
      )

      add(:board, :text, null: false)
      add(:policy, :text, null: false)
      add(:watch, {:array, :text}, null: false)
      add(:expires, :bigint)
      add(:reports, :map, null: false)
    end

    create(index(:consensus_cache, [:watch], using: :gin))

    execute("""
    CREATE FUNCTION consensus_revoke_cache() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
      DELETE FROM consensus_cache WHERE watch @> ARRAY[OLD.did::text];
      RETURN NULL;
    END $$;
    """)

    execute("""
    CREATE TRIGGER consensus_revoke AFTER DELETE OR UPDATE OF verification_grants,custody_class,did ON hosted_accounts
    FOR EACH ROW EXECUTE FUNCTION consensus_revoke_cache()
    """)
  end

  def down do
    execute("DROP TRIGGER consensus_revoke ON hosted_accounts")
    execute("DROP FUNCTION consensus_revoke_cache()")
    drop(table(:consensus_cache))
  end
end
