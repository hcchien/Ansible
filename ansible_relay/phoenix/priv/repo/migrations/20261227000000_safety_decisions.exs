defmodule AnsibleRelay.Repo.Migrations.SafetyDecisions do
  use Ecto.Migration

  def change do
    alter table(:safety_events) do
      add(:reviewer_did, :string)
      add(:decision_reason, :text)
      add(:reviewed_at, :utc_datetime_usec)
    end

    create(index(:safety_events, [:status, :id]))
  end
end
