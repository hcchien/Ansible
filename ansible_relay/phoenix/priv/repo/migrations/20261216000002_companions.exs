defmodule AnsibleRelay.Repo.Migrations.Companions do
  use Ecto.Migration

  def change do
    create table(:companion_events, primary_key: false) do
      add(:board, :text, primary_key: true)
      add(:post, :text, primary_key: true)
      add(:state, :map, null: false)
    end
  end
end
