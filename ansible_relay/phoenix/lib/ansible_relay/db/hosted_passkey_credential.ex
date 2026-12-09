defmodule AnsibleRelay.Db.HostedPasskeyCredential do
  @moduledoc """
  WebAuthn Passkey public key bound to a V3 `hosted_custody` account.

  Supports both on-device platform authenticators (FaceID / TouchID) and
  cross-device WebAuthn Hybrid Transport (QR Code + BLE/caBLE).
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:credential_id, :binary, autogenerate: false}
  schema "hosted_passkey_credentials" do
    field(:account_id, :binary_id)
    field(:account_did, :string)
    field(:cose_key, :binary)
    field(:sign_count, :integer, default: 0)
    field(:transports, {:array, :string}, default: [])
    field(:label, :string)
    field(:last_used_at, :utc_datetime_usec)

    timestamps(type: :utc_datetime_usec)
  end

  def changeset(struct, attrs) do
    struct
    |> cast(attrs, [
      :credential_id,
      :account_id,
      :account_did,
      :cose_key,
      :sign_count,
      :transports,
      :label,
      :last_used_at
    ])
    |> validate_required([:credential_id, :account_id, :account_did, :cose_key])
    |> validate_number(:sign_count, greater_than_or_equal_to: 0)
    |> unique_constraint(:credential_id, name: :hosted_passkey_credentials_pkey)
  end
end
