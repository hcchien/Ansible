defmodule AnsibleRelay.Db.LegacyAccountMapping do
  @moduledoc "Operator-authorized data snapshot receipt; never an authentication alias."
  use Ecto.Schema

  @primary_key {:source_did, :string, autogenerate: false}
  schema "legacy_account_mappings" do
    field(:source_handle, :string)
    field(:target_did, :string)
    field(:consent_ref, :string)
    field(:fingerprint, :string)
    field(:summary, :map)
    field(:completed_at, :utc_datetime_usec)
  end
end
