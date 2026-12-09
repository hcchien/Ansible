defmodule AnsibleRelay.Repo.Migrations.CreateHostedContents do
  use Ecto.Migration

  def up do
    # Serialize the snapshot and cutover against in-flight legacy inserts.
    execute("LOCK TABLE ops IN SHARE ROW EXCLUSIVE MODE")

    create table(:hosted_contents, primary_key: false) do
      add(:sequence, :bigserial, primary_key: true)
      add(:publication_id, :string, null: false)
      add(:entity_type, :string, null: false)
      add(:entity_id, :string, null: false)
      add(:author_did, :string, null: false)
      add(:author_handle, :string)
      add(:board_id, :string)
      add(:thread_id, :string)
      add(:payload, :map, null: false, default: %{})
      add(:visibility, :string, null: false, default: "public")
      add(:deleted, :boolean, null: false, default: false)
      add(:revision, :integer, null: false, default: 1)
      add(:trust_tier, :integer, null: false, default: 0)
      add(:reputation_tier, :string, null: false, default: "basic")
      add(:sig_verified, :boolean, null: false, default: true)
      add(:signed_document, :map, null: false)
      add(:signature, :text, null: false)
      add(:signature_format, :string, null: false)
      add(:public_key_hex, :string, null: false)
      add(:key_version, :integer, null: false, default: 1)
      add(:created_at, :utc_datetime_usec, null: false)
      timestamps(type: :utc_datetime_usec)
    end

    create(unique_index(:hosted_contents, [:publication_id]))

    create(
      unique_index(:hosted_contents, [:entity_type, :entity_id],
        where: "entity_type <> 'follow'",
        name: :hosted_content_entity_unique
      )
    )

    create(
      unique_index(:hosted_contents, [:author_did, :entity_id],
        where: "entity_type = 'follow'",
        name: :hosted_content_follow_unique
      )
    )

    create(index(:hosted_contents, [:board_id, :sequence]))
    create(index(:hosted_contents, [:thread_id, :sequence]))
    create(index(:hosted_contents, [:author_did, :sequence]))

    # One-time adoption of already accepted hosted publications. Preserve the
    # exact legacy signed document and mark its format; do not invent a new
    # signature or replay/project ops during normal V3 requests.
    execute("""
    INSERT INTO hosted_contents (publication_id, entity_type, entity_id, author_did,
      author_handle, board_id, thread_id, payload, visibility, deleted, revision,
      trust_tier, reputation_tier, signed_document, signature, signature_format,
      public_key_hex, key_version, created_at, inserted_at, updated_at)
    SELECT o.op_id, o.entity_type, o.entity_id, o.author_did, a.handle,
      COALESCE(o.body->>'boardId', o.body->>'board_id', f.board_id),
      COALESCE(o.body->>'threadId', o.body->>'thread_id', f.thread_id),
      CASE WHEN o.op_type = 'delete' THEN '{}'::jsonb ELSE o.body END,
      COALESCE(o.body->>'visibility', 'public'), o.op_type = 'delete', 1,
      a.trust_tier, CASE a.trust_tier WHEN 2 THEN 'verified_human' WHEN 1 THEN 'sms_verified' ELSE 'basic' END,
      jsonb_build_object('author_did', o.author_did, 'entity_type', o.entity_type,
        'entity_id', o.entity_id, 'op_id', o.op_id, 'op_type', o.op_type, 'payload', o.payload),
      o.signature, 'elix.op.v1', a.public_key_hex, a.key_version,
      COALESCE(f.created_at, o.inserted_at), o.inserted_at, o.updated_at
    FROM (
      SELECT DISTINCT ON (entity_type, entity_id, CASE WHEN entity_type = 'follow' THEN author_did ELSE '' END)
        ops.*, payload::jsonb AS body
      FROM ops
      WHERE author_did IN (SELECT did FROM hosted_accounts)
        AND entity_type IN ('thread','post','comment','murmur','note','context_note','reaction','follow','profile')
      ORDER BY entity_type, entity_id, CASE WHEN entity_type = 'follow' THEN author_did ELSE '' END, id DESC
    ) o
    JOIN hosted_accounts a ON a.did = o.author_did
    LEFT JOIN LATERAL (SELECT * FROM read_feed_items f
      WHERE f.entity_type = o.entity_type AND f.entity_id = o.entity_id
      ORDER BY f.log_id LIMIT 1) f ON true
    WHERE COALESCE(o.body->>'visibility', 'public') IN ('public','unlisted')
    ORDER BY COALESCE(f.created_at, o.inserted_at), o.id
    """)

    execute("""
    CREATE FUNCTION reject_hosted_op_after_v3_cutover() RETURNS trigger AS $$
    BEGIN
      IF EXISTS (SELECT 1 FROM hosted_accounts WHERE did = NEW.author_did) THEN
        RAISE EXCEPTION 'hosted_content_requires_v3_crud' USING ERRCODE = '23514';
      END IF;
      RETURN NEW;
    END;
    $$ LANGUAGE plpgsql
    """)

    execute("""
    CREATE TRIGGER reject_hosted_op_after_v3_cutover
    BEFORE INSERT ON ops FOR EACH ROW
    EXECUTE FUNCTION reject_hosted_op_after_v3_cutover()
    """)
  end

  def down do
    execute("DROP TRIGGER IF EXISTS reject_hosted_op_after_v3_cutover ON ops")
    execute("DROP FUNCTION IF EXISTS reject_hosted_op_after_v3_cutover()")
    drop(table(:hosted_contents))
  end
end
