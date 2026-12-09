defmodule AnsibleRelay.Db.ReadFeedItem do
  @moduledoc """
  In-process Read Plane projection of verified public ops in the unified V3
  Modular Monolith (eliminates standalone AppView HTTP polling & lag).
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:op_id, :string, autogenerate: false}
  schema "read_feed_items" do
    field(:log_id, :integer)
    field(:author_did, :string)
    field(:author_handle, :string)
    field(:entity_type, :string)
    field(:entity_id, :string)
    field(:board_id, :string)
    field(:thread_id, :string)
    field(:visibility, :string, default: "public")
    field(:payload, :map, default: %{})
    field(:reputation_tier, :string, default: "basic")
    field(:trust_tier, :integer, default: 0)
    field(:sig_verified, :boolean, default: true)
    field(:deleted, :boolean, default: false)
    field(:created_at, :utc_datetime_usec)

    timestamps(type: :utc_datetime_usec)
  end

  def changeset(struct, attrs) do
    struct
    |> cast(attrs, [
      :op_id,
      :log_id,
      :author_did,
      :author_handle,
      :entity_type,
      :entity_id,
      :board_id,
      :thread_id,
      :visibility,
      :payload,
      :reputation_tier,
      :trust_tier,
      :sig_verified,
      :deleted,
      :created_at
    ])
    |> validate_required([
      :op_id,
      :log_id,
      :author_did,
      :entity_type,
      :entity_id,
      :payload,
      :reputation_tier,
      :trust_tier,
      :created_at
    ])
  end
end
