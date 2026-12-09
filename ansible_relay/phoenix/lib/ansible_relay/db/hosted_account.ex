defmodule AnsibleRelay.Db.HostedAccount do
  @moduledoc """
  V3 `hosted_custody` account backed by a canonical `did:elix` identity.

  Under Engineering Constitution V2.0 Base Rule 1:
    * `custody_class` is explicitly `"hosted_custody"` until the user exports
      key control (`exported_at` set, `encrypted_private_key` wiped).
    * `auth_subject_hash` is a keyed HMAC of the login identifier (Passkey
      credential ID / email / OAuth subject) so raw contact info is never
      stored in plaintext.
    * `trust_tier` tracks the V3 3-tier ladder (`0` = Lv.0 guest/basic,
      `1` = Lv.1 SMS verified, `2` = Lv.2 Passport NFC / TW FidO).
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "hosted_accounts" do
    field(:did, :string)
    field(:handle, :string)
    field(:auth_method, :string)
    field(:auth_subject_hash, :string)
    field(:custody_class, :string, default: "hosted_custody")
    field(:trust_tier, :integer, default: 0)
    field(:verified_attributes, {:array, :string}, default: [])
    field(:verification_grants, :map, default: %{})
    field(:public_key_hex, :string)
    field(:encrypted_private_key, :binary)
    field(:key_version, :integer, default: 1)
    field(:genesis_commitment, :map)
    field(:exported_at, :utc_datetime_usec)

    timestamps(type: :utc_datetime_usec)
  end

  def changeset(struct, attrs) do
    struct
    |> cast(attrs, [
      :did,
      :handle,
      :auth_method,
      :auth_subject_hash,
      :custody_class,
      :trust_tier,
      :verified_attributes,
      :verification_grants,
      :public_key_hex,
      :encrypted_private_key,
      :key_version,
      :genesis_commitment,
      :exported_at
    ])
    |> validate_required([
      :did,
      :handle,
      :auth_method,
      :auth_subject_hash,
      :custody_class,
      :trust_tier,
      :public_key_hex,
      :key_version,
      :genesis_commitment
    ])
    |> validate_inclusion(:auth_method, ~w(passkey email oauth))
    |> validate_inclusion(:custody_class, ~w(hosted_custody self_custody))
    |> validate_inclusion(:trust_tier, [0, 1, 2])
    |> unique_constraint(:did)
    |> unique_constraint(:handle)
    |> unique_constraint(:auth_subject_hash,
      name: :hosted_accounts_auth_method_auth_subject_hash_index
    )
  end
end
