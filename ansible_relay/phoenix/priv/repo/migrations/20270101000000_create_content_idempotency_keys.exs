defmodule AnsibleRelay.Repo.Migrations.CreateContentIdempotencyKeys do
  use Ecto.Migration

  @moduledoc """
  Idempotency-Key records for POST /api/v3/content, scoped to (account_id, key).

  Must run BEFORE deploying the Relay build that reads this table.
  Rollback drops the table (only retry receipts are lost; published content is
  untouched).
  """

  def up do
    create table(:content_idempotency_keys, primary_key: false) do
      add(
        :account_id,
        references(:hosted_accounts, type: :binary_id, on_delete: :delete_all),
        null: false
      )

      add(:idempotency_key, :text, null: false)
      add(:request_hash, :binary, null: false)
      # NULL once the published content has been deleted (receipt purged).
      add(:response_status, :integer)
      add(:response_body, :text)
      add(:entity_type, :text, null: false)
      add(:entity_id, :text, null: false)
      add(:publication_id, :text)
      add(:purged_at, :utc_datetime_usec)
      add(:created_at, :utc_datetime_usec, null: false)
      add(:expires_at, :utc_datetime_usec, null: false)
    end

    execute(
      "ALTER TABLE content_idempotency_keys ADD CONSTRAINT content_idempotency_keys_pkey PRIMARY KEY (account_id, idempotency_key)"
    )

    create(
      constraint(:content_idempotency_keys, :content_idempotency_keys_key_format,
        check: "char_length(idempotency_key) BETWEEN 1 AND 255"
      )
    )

    create(index(:content_idempotency_keys, [:expires_at], name: :content_idempotency_expires))

    create(
      index(:content_idempotency_keys, [:entity_type, :entity_id],
        name: :content_idempotency_entity
      )
    )
  end

  def down do
    drop(table(:content_idempotency_keys))
  end
end
