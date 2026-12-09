defmodule AnsibleRelay.Repo.Migrations.CreateHostedAccountsAndSessions do
  use Ecto.Migration

  def change do
    create table(:hosted_accounts, primary_key: false) do
      add(:id, :binary_id, primary_key: true)
      add(:did, :string, null: false)
      add(:handle, :string, null: false)
      add(:auth_method, :string, null: false)
      add(:auth_subject_hash, :string, null: false)
      add(:custody_class, :string, null: false, default: "hosted_custody")
      add(:trust_tier, :integer, null: false, default: 0)
      add(:public_key_hex, :string, null: false)
      add(:encrypted_private_key, :binary)
      add(:key_version, :integer, null: false, default: 1)
      add(:genesis_commitment, :map, null: false)
      add(:exported_at, :utc_datetime_usec)

      timestamps(type: :utc_datetime_usec)
    end

    create(unique_index(:hosted_accounts, [:did]))
    create(unique_index(:hosted_accounts, [:handle]))
    create(unique_index(:hosted_accounts, [:auth_method, :auth_subject_hash]))

    create table(:hosted_sessions, primary_key: false) do
      add(:token_hash, :string, primary_key: true)
      add(:account_id, references(:hosted_accounts, type: :binary_id, on_delete: :delete_all), null: false)
      add(:did, :string, null: false)
      add(:client_type, :string, null: false)
      add(:integrity_platform, :string, null: false)
      add(:scopes, {:array, :string}, null: false, default: [])
      add(:expires_at, :utc_datetime_usec, null: false)
      add(:revoked_at, :utc_datetime_usec)

      timestamps(type: :utc_datetime_usec)
    end

    create(index(:hosted_sessions, [:account_id]))
    create(index(:hosted_sessions, [:did]))
    create(index(:hosted_sessions, [:expires_at]))
  end
end
