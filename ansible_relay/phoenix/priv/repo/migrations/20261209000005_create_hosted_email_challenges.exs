defmodule AnsibleRelay.Repo.Migrations.CreateHostedEmailChallenges do
  use Ecto.Migration

  def change do
    create table(:hosted_email_challenges, primary_key: false) do
      add(:challenge_id, :string, primary_key: true)
      add(:purpose, :string, null: false)
      add(:handle, :string)
      add(:email_hmac, :string, null: false)
      add(:code_hash, :string, null: false)
      add(:attempts, :integer, null: false, default: 0)
      add(:expires_at, :utc_datetime_usec, null: false)
      add(:consumed_at, :utc_datetime_usec)

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create(index(:hosted_email_challenges, [:email_hmac]))
    create(index(:hosted_email_challenges, [:expires_at]))
  end
end
