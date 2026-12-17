defmodule AnsibleRelay.Repo.Migrations.LegacyClaimChallenges do
  use Ecto.Migration

  def change do
    create table(:legacy_claim_challenges, primary_key: false) do
      add(:digest, :binary, primary_key: true)
      add(:expires_at, :bigint, null: false)
    end

    create(index(:private_author_subscriptions, [:author_did]))
    create(index(:legacy_claim_challenges, [:expires_at]))
  end
end
