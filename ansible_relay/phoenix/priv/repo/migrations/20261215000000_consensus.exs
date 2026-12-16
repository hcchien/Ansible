defmodule AnsibleRelay.Repo.Migrations.Consensus do
  use Ecto.Migration

  def change do
    create table(:consensus_topics, primary_key: false) do
      add(:id, :string, primary_key: true)
      add(:board, :string, null: false)
      add(:creation, :string, null: false)
      add(:state, :map, null: false)
    end

    create(unique_index(:consensus_topics, [:board, :creation]))

    create table(:consensus_responses, primary_key: false) do
      add(:topic, references(:consensus_topics, type: :string, on_delete: :delete_all),
        primary_key: true
      )

      add(:participant, :string, primary_key: true)
      add(:sid, :string, primary_key: true)
      add(:version, :bigint, null: false)
      add(:tier, :integer)
      add(:box, :map)
    end

    create table(:consensus_snapshots, primary_key: false) do
      add(:topic, references(:consensus_topics, type: :string, on_delete: :delete_all),
        primary_key: true
      )

      add(:cohort, :string, primary_key: true)
      add(:revision, :bigint, primary_key: true)
      add(:report, :map, null: false)
    end
  end
end
