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

    create(index(:content_idempotency_keys, [:entity_id], name: :content_idempotency_entity_id))

    # Runs inside whichever transaction removes the content, including direct
    # SQL cleanup, so every removal path purges the stored receipt atomically.
    execute("""
    CREATE FUNCTION purge_content_idempotency_receipts() RETURNS trigger AS $$
    BEGIN
      PERFORM pg_advisory_xact_lock(
        hashtextextended('content-idempotency-receipt:' || OLD.entity_id, 0)
      );

      UPDATE content_idempotency_keys k
      SET response_status = NULL, response_body = NULL,
          purged_at = (now() AT TIME ZONE 'utc')
      WHERE k.entity_type = OLD.entity_type
        AND k.entity_id = OLD.entity_id
        AND k.purged_at IS NULL
        AND (
          OLD.entity_type <> 'follow'
          OR (k.response_body::json ->> 'author_did') = OLD.author_did
          OR EXISTS (
            SELECT 1 FROM hosted_accounts a
            WHERE a.id = k.account_id AND a.did = OLD.author_did
          )
        );

      RETURN NULL;
    END;
    $$ LANGUAGE plpgsql
    """)

    execute("""
    CREATE TRIGGER hosted_contents_purge_idempotency_on_softdelete
    AFTER UPDATE ON hosted_contents
    FOR EACH ROW
    WHEN (
      NEW.deleted IS TRUE AND
      (OLD.deleted IS DISTINCT FROM TRUE OR NEW.publication_id IS DISTINCT FROM OLD.publication_id)
    )
    EXECUTE PROCEDURE purge_content_idempotency_receipts()
    """)

    execute("""
    CREATE TRIGGER hosted_contents_purge_idempotency_on_delete
    AFTER DELETE ON hosted_contents
    FOR EACH ROW
    EXECUTE PROCEDURE purge_content_idempotency_receipts()
    """)

    # Moderation removal hides content without setting hosted_contents.deleted.
    # The read overlay removes by entity_id, independent of entity type.
    execute("""
    CREATE FUNCTION purge_moderated_content_idempotency_receipts() RETURNS trigger AS $$
    BEGIN
      PERFORM pg_advisory_xact_lock(
        hashtextextended('content-idempotency-receipt:' || NEW.target_ref, 0)
      );

      UPDATE content_idempotency_keys k
      SET response_status = NULL, response_body = NULL,
          purged_at = (now() AT TIME ZONE 'utc')
      WHERE k.entity_id = NEW.target_ref
        AND k.purged_at IS NULL
        AND (
          NEW.action = 'remove_post_from_board'
          OR (NEW.action = 'hide_context_note' AND k.entity_type = 'context_note')
        );

      RETURN NULL;
    END;
    $$ LANGUAGE plpgsql
    """)

    execute("""
    CREATE TRIGGER forum_host_moderation_purge_idempotency
    AFTER INSERT ON forum_host_moderation_actions
    FOR EACH ROW
    WHEN (NEW.action IN ('remove_post_from_board', 'hide_context_note'))
    EXECUTE PROCEDURE purge_moderated_content_idempotency_receipts()
    """)
  end

  def down do
    execute(
      "DROP TRIGGER forum_host_moderation_purge_idempotency ON forum_host_moderation_actions"
    )

    execute("DROP TRIGGER hosted_contents_purge_idempotency_on_delete ON hosted_contents")
    execute("DROP TRIGGER hosted_contents_purge_idempotency_on_softdelete ON hosted_contents")
    execute("DROP FUNCTION purge_moderated_content_idempotency_receipts()")
    execute("DROP FUNCTION purge_content_idempotency_receipts()")
    drop(table(:content_idempotency_keys))
  end
end
