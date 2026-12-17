defmodule AnsibleRelay.Repo.Migrations.ConsensusWitnessVotes do
  use Ecto.Migration

  def change do
    alter table(:consensus_responses) do
      add(:witnessed, :boolean, default: false, null: false)
    end

    create(
      index(:consensus_responses, [:topic, :participant], where: "witnessed AND box IS NOT NULL")
    )
  end
end
