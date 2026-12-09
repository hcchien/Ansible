defmodule AnsibleRelay.Db.HostedContent do
  @moduledoc "Authoritative current content and its publication signature. Not an Op log or projection."
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:sequence, :id, autogenerate: true}
  schema "hosted_contents" do
    field(:publication_id, :string)
    field(:entity_type, :string)
    field(:entity_id, :string)
    field(:author_did, :string)
    field(:author_handle, :string)
    field(:board_id, :string)
    field(:thread_id, :string)
    field(:payload, :map, default: %{})
    field(:visibility, :string, default: "public")
    field(:deleted, :boolean, default: false)
    field(:revision, :integer, default: 1)
    field(:trust_tier, :integer, default: 0)
    field(:reputation_tier, :string, default: "basic")
    field(:sig_verified, :boolean, default: true)
    field(:signed_document, :map)
    field(:signature, :string)
    field(:signature_format, :string)
    field(:public_key_hex, :string)
    field(:key_version, :integer)
    field(:created_at, :utc_datetime_usec)
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(row, attrs) do
    row
    |> cast(attrs, __schema__(:fields) -- [:sequence, :inserted_at, :updated_at])
    |> validate_required([
      :publication_id,
      :entity_type,
      :entity_id,
      :author_did,
      :signed_document,
      :signature,
      :signature_format,
      :public_key_hex,
      :key_version,
      :created_at
    ])
    |> unique_constraint(:publication_id)
    |> unique_constraint(:entity_id, name: :hosted_content_entity_unique)
    |> unique_constraint(:entity_id, name: :hosted_content_follow_unique)
  end
end
