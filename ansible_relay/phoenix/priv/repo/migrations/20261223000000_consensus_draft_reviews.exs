defmodule AnsibleRelay.Repo.Migrations.ConsensusDraftReviews do
  use Ecto.Migration

  def change do
    # Private append-only decisions. The news writer has no access to this table.
    create table(:consensus_draft_reviews, primary_key: false) do
      add(:event_id, :uuid, primary_key: true)
      add(:revision, :bigint, primary_key: true)
      add(:version, :integer, primary_key: true)
      add(:board, :text, null: false)
      add(:actor, :text, null: false)
      add(:decision, :text, null: false)
      add(:edits, :map)
      add(:reason, :text)
      add(:request_digest, :text, null: false)
      add(:topic, :text)
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create(
      unique_index(:consensus_draft_reviews, [:event_id],
        where: "decision='publish'",
        name: :one_publication_per_event
      )
    )
  end
end
