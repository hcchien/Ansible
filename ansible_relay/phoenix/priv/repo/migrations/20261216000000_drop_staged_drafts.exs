defmodule AnsibleRelay.Repo.Migrations.DropStagedDrafts do
  use Ecto.Migration

  def up do
    drop_if_exists(table(:staged_drafts))
  end

  # A rollback restores the schema only. Unpublished text must stay erased.
  def down do
    create table(:staged_drafts, primary_key: false) do
      add(:handoff_id, :string, primary_key: true)

      add(:account_id, references(:hosted_accounts, type: :binary_id, on_delete: :delete_all),
        null: false
      )

      add(:did, :string, null: false)
      add(:board_id, :string, null: false)
      add(:entity_type, :string, null: false)
      add(:payload, :map, null: false, default: %{})
      add(:required_tier, :integer, null: false)
      add(:status, :string, null: false, default: "pending_verification")
      add(:published_op_id, :string)
      add(:expires_at, :utc_datetime_usec, null: false)

      timestamps(type: :utc_datetime_usec)
    end

    create(index(:staged_drafts, [:account_id, :status]))
    create(index(:staged_drafts, [:expires_at]))
  end
end
