defmodule AnsibleRelay.Repo.Migrations.CreateReadModelProjections do
  use Ecto.Migration

  def change do
    create table(:read_feed_items, primary_key: false) do
      add(:op_id, :string, primary_key: true)
      add(:log_id, :bigint, null: false)
      add(:author_did, :string, null: false)
      add(:author_handle, :string)
      add(:entity_type, :string, null: false)
      add(:entity_id, :string, null: false)
      add(:board_id, :string)
      add(:thread_id, :string)
      add(:visibility, :string, default: "public")
      add(:payload, :map, null: false, default: %{})
      add(:reputation_tier, :string, null: false, default: "basic")
      add(:trust_tier, :integer, null: false, default: 0)
      add(:sig_verified, :boolean, null: false, default: true)
      add(:deleted, :boolean, null: false, default: false)
      add(:created_at, :utc_datetime_usec, null: false)

      timestamps(type: :utc_datetime_usec)
    end

    create(index(:read_feed_items, [:log_id]))
    create(index(:read_feed_items, [:author_did, :log_id]))
    create(index(:read_feed_items, [:board_id, :log_id]))
    create(index(:read_feed_items, [:thread_id, :log_id]))
    create(index(:read_feed_items, [:entity_type, :entity_id]))
    create(index(:read_feed_items, [:trust_tier, :log_id]))

    create table(:read_follow_edges, primary_key: false) do
      add(:follower_did, :string, primary_key: true)
      add(:author_did, :string, primary_key: true)
      add(:created_at, :utc_datetime_usec, null: false)
    end

    create(index(:read_follow_edges, [:author_did]))
  end
end
