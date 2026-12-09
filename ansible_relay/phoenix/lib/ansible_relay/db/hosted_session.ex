defmodule AnsibleRelay.Db.HostedSession do
  @moduledoc """
  Durable session record for V3 Thin Clients (Web `httpOnly` cookie & Native
  Keychain/Keystore bearer token). Only the SHA-256 hash of the opaque token
  is persisted.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:token_hash, :string, autogenerate: false}
  schema "hosted_sessions" do
    belongs_to(:account, AnsibleRelay.Db.HostedAccount, type: :binary_id)
    field(:did, :string)
    field(:client_type, :string)
    field(:integrity_platform, :string)
    field(:scopes, {:array, :string}, default: [])
    field(:expires_at, :utc_datetime_usec)
    field(:revoked_at, :utc_datetime_usec)

    timestamps(type: :utc_datetime_usec)
  end

  def changeset(struct, attrs) do
    struct
    |> cast(attrs, [
      :token_hash,
      :account_id,
      :did,
      :client_type,
      :integrity_platform,
      :scopes,
      :expires_at,
      :revoked_at
    ])
    |> validate_required([
      :token_hash,
      :account_id,
      :did,
      :client_type,
      :integrity_platform,
      :expires_at
    ])
    |> validate_inclusion(:client_type, ~w(web ios android))
  end
end
