defmodule AnsibleRelay.Db.HostedWebauthnChallenge do
  @moduledoc """
  Single-use short-lived WebAuthn ceremony challenge for V3 Passkey
  registration and discoverable / cross-device QR login.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:challenge_id, :string, autogenerate: false}
  schema "hosted_webauthn_challenges" do
    field(:kind, :string)
    field(:handle, :string)
    field(:wax_challenge, :binary)
    field(:expires_at, :utc_datetime_usec)
    field(:consumed_at, :utc_datetime_usec)

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  def changeset(struct, attrs) do
    struct
    |> cast(attrs, [:challenge_id, :kind, :handle, :wax_challenge, :expires_at, :consumed_at])
    |> validate_required([:challenge_id, :kind, :wax_challenge, :expires_at])
    |> validate_inclusion(:kind, ~w(register login))
  end
end
