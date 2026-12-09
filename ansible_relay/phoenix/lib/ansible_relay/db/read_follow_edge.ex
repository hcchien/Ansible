defmodule AnsibleRelay.Db.ReadFollowEdge do
  @moduledoc """
  Directed follow edge projected synchronously when a public `follow` op is
  accepted by the unified Elix Core API.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key false
  schema "read_follow_edges" do
    field(:follower_did, :string, primary_key: true)
    field(:author_did, :string, primary_key: true)
    field(:created_at, :utc_datetime_usec)
  end

  def changeset(struct, attrs) do
    struct
    |> cast(attrs, [:follower_did, :author_did, :created_at])
    |> validate_required([:follower_did, :author_did, :created_at])
  end
end
