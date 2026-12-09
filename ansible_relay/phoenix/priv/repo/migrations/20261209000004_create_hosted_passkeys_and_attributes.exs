defmodule AnsibleRelay.Repo.Migrations.CreateHostedPasskeysAndAttributes do
  use Ecto.Migration

  def change do
    alter table(:hosted_accounts) do
      add(:verified_attributes, {:array, :string}, null: false, default: [])
    end

    create table(:hosted_passkey_credentials, primary_key: false) do
      add(:credential_id, :binary, primary_key: true)
      add(:account_id, references(:hosted_accounts, type: :binary_id, on_delete: :delete_all), null: false)
      add(:account_did, :string, null: false)
      add(:cose_key, :binary, null: false)
      add(:sign_count, :integer, null: false, default: 0)
      add(:transports, {:array, :string}, null: false, default: [])
      add(:label, :string)
      add(:last_used_at, :utc_datetime_usec)

      timestamps(type: :utc_datetime_usec)
    end

    create(index(:hosted_passkey_credentials, [:account_id]))
    create(index(:hosted_passkey_credentials, [:account_did]))

    create table(:hosted_webauthn_challenges, primary_key: false) do
      add(:challenge_id, :string, primary_key: true)
      add(:kind, :string, null: false)
      add(:handle, :string)
      add(:wax_challenge, :binary, null: false)
      add(:expires_at, :utc_datetime_usec, null: false)
      add(:consumed_at, :utc_datetime_usec)

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create(index(:hosted_webauthn_challenges, [:expires_at]))
  end
end
