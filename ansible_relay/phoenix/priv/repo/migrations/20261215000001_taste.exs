defmodule AnsibleRelay.Repo.Migrations.Taste do
  use Ecto.Migration

  def change do
    create table(:taste_reviews, primary_key: false) do
      add(:board, :text, primary_key: true)
      add(:post, :text, primary_key: true)
      add(:state, :map, null: false)
    end
  end
end
