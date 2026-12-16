defmodule AnsibleRelay.Repo.Migrations.CreateLegacyAccountMappings do
  use Ecto.Migration

  def change do
    create table(:legacy_account_mappings, primary_key: false) do
      add(:source_did, :text, primary_key: true)
      add(:source_handle, :text, null: false)
      add(:target_did, :text, null: false)
      add(:consent_ref, :text, null: false)
      add(:fingerprint, :text, null: false)
      add(:summary, :map, null: false)
      add(:completed_at, :utc_datetime_usec, null: false)
    end

    create(index(:legacy_account_mappings, [:target_did]))
    create(index(:legacy_account_mappings, [:source_handle]))

    create(
      constraint(:legacy_account_mappings, :different_legacy_target,
        check: "source_did <> target_did"
      )
    )
  end
end
