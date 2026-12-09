defmodule AnsibleRelay.Repo.Migrations.AddHostedVerificationGrants do
  use Ecto.Migration

  def up do
    alter table(:hosted_accounts) do
      add(:verification_grants, :map, null: false, default: %{})
    end

    # Preserve already-accepted qualifications, not session lifetime. Historical
    # records have no source/expiry metadata; do not invent either on login.
    execute("""
    UPDATE hosted_accounts
    SET verification_grants = jsonb_build_object('legacy', jsonb_build_object(
      'tier', trust_tier, 'status', 'active', 'verified_at', updated_at,
      'expires_at', NULL, 'attributes',
      COALESCE((SELECT jsonb_object_agg(a, jsonb_build_object('status', 'active', 'expires_at', NULL))
                FROM unnest(verified_attributes) a), '{}'::jsonb)))
    WHERE trust_tier > 0
    """)
  end

  def down do
    alter table(:hosted_accounts) do
      remove(:verification_grants)
    end
  end
end
