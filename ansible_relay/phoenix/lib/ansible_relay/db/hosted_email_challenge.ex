defmodule AnsibleRelay.Db.HostedEmailChallenge do
  @moduledoc """
  Single-use Email OTP ownership proof challenge for V3 `hosted_custody`.

  Stores ONLY `email_hmac` (never plaintext email) and `code_hash` (HMAC of
  the 6-digit OTP) with a strict attempt cap and short TTL.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:challenge_id, :string, autogenerate: false}
  schema "hosted_email_challenges" do
    field(:purpose, :string)
    field(:handle, :string)
    field(:email_hmac, :string)
    field(:code_hash, :string)
    field(:attempts, :integer, default: 0)
    field(:expires_at, :utc_datetime_usec)
    field(:consumed_at, :utc_datetime_usec)

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  def changeset(struct, attrs) do
    struct
    |> cast(attrs, [
      :challenge_id,
      :purpose,
      :handle,
      :email_hmac,
      :code_hash,
      :attempts,
      :expires_at,
      :consumed_at
    ])
    |> validate_required([:challenge_id, :purpose, :email_hmac, :code_hash, :expires_at])
    |> validate_inclusion(:purpose, ~w(register login))
  end
end
