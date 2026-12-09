defmodule AnsibleRelay.Db.StagedDraft do
  @moduledoc """
  Short-lived server-staged draft for cross-device verification handoff
  (desktop draft → scan QR on phone → Lv.1/Lv.2 verification → auto-publish).

  Constitution V2.0 Base Rule 2 guarantees:
    * Requires explicit user disclosure (`staging_disclosed: true`).
    * Strictly public-target drafts only (`visibility == "private"` rejected).
    * Bounded short TTL (default 15 minutes, max 30 minutes).
    * Payload is wiped immediately on publish, cancellation, or expiry.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:handoff_id, :string, autogenerate: false}
  schema "staged_drafts" do
    belongs_to(:account, AnsibleRelay.Db.HostedAccount, type: :binary_id)
    field(:did, :string)
    field(:board_id, :string)
    field(:entity_type, :string)
    field(:payload, :map, default: %{})
    field(:required_tier, :integer)
    field(:status, :string, default: "pending_verification")
    field(:published_op_id, :string)
    field(:expires_at, :utc_datetime_usec)

    timestamps(type: :utc_datetime_usec)
  end

  def changeset(struct, attrs) do
    struct
    |> cast(attrs, [
      :handoff_id,
      :account_id,
      :did,
      :board_id,
      :entity_type,
      :payload,
      :required_tier,
      :status,
      :published_op_id,
      :expires_at
    ])
    |> validate_required([
      :handoff_id,
      :account_id,
      :did,
      :board_id,
      :entity_type,
      :payload,
      :required_tier,
      :status,
      :expires_at
    ])
    |> validate_inclusion(:entity_type, ~w(thread post))
    |> validate_inclusion(:required_tier, [1, 2])
    |> validate_inclusion(:status, ~w(pending_verification published expired cancelled))
  end
end
