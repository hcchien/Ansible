defmodule AnsibleRelay.Repo.Migrations.RemoveLaunchDemoContent do
  use Ecto.Migration

  # Administrative removal of explicitly identified fixtures, not a reset of
  # user content. Keep accounts, credentials and manually-created boards intact.
  def up, do: Enum.each(cleanup_statements(), &execute/1)
  def down, do: :ok

  def cleanup_statements do
    slugs =
      ~w(open-square tw-current-affairs tech-engineering finance-investing digital-life elix-feedback)

    thread_ids = Enum.map_join(slugs, ",", &"'thr_v3_seed_#{&1}'")
    intent_ids = Enum.map_join(slugs, ",", &"'v3_seed_board_#{&1}'")

    [
      "LOCK TABLE hosted_contents, ops, read_feed_items, forum_host_boards IN SHARE ROW EXCLUSIVE MODE",
      """
      CREATE FUNCTION pg_temp.elix_demo_payload(raw text) RETURNS jsonb AS $$
      BEGIN
        RETURN raw::jsonb;
      EXCEPTION WHEN invalid_text_representation THEN
        RETURN convert_from(decode(raw, 'base64'), 'UTF8')::jsonb;
      END;
      $$ LANGUAGE plpgsql
      """,
      """
      CREATE TEMP TABLE elix_demo_entities ON COMMIT DROP AS
      SELECT DISTINCT author_did, entity_type, entity_id FROM (
        SELECT author_did, entity_type, entity_id FROM hosted_contents
        UNION SELECT author_did, entity_type, entity_id FROM read_feed_items
        UNION SELECT author_did, entity_type, entity_id FROM ops
      ) content
      WHERE author_did IN (SELECT did FROM hosted_accounts WHERE handle = 'elix_plaza_host')
        AND entity_type = 'thread' AND entity_id IN (#{thread_ids})
      """,
      """
      CREATE TEMP TABLE elix_demo_boards ON COMMIT DROP AS
      SELECT hosted_board_id FROM forum_host_boards b WHERE
        hosted_board_id IN (
          SELECT result_id FROM forum_host_accepted_intents
          WHERE intent_id IN (#{intent_ids}) AND action = 'create_board'
            AND result_kind = 'forum_host_board'
            AND author_did IN (SELECT did FROM hosted_accounts WHERE handle = 'elix_plaza_host')
        ) OR (
          hosted_board_id = 'general' AND title = 'General'
          AND description = 'General discussion' AND tags::text[] = ARRAY['starter']::text[]
          AND NOT EXISTS (SELECT 1 FROM forum_host_accepted_intents i
            WHERE i.result_id = b.hosted_board_id AND i.action = 'create_board')
        )
      """,
      """
      DO $$ BEGIN
        IF EXISTS (
          SELECT 1 FROM (
            SELECT author_did, entity_type, entity_id, board_id, thread_id FROM hosted_contents
            UNION ALL SELECT author_did, entity_type, entity_id, board_id, thread_id FROM read_feed_items
            UNION ALL SELECT author_did, entity_type, entity_id,
              COALESCE(pg_temp.elix_demo_payload(payload)->>'boardId', pg_temp.elix_demo_payload(payload)->>'board_id'),
              COALESCE(pg_temp.elix_demo_payload(payload)->>'threadId', pg_temp.elix_demo_payload(payload)->>'thread_id') FROM ops
          ) c WHERE (c.board_id IN (SELECT hosted_board_id FROM elix_demo_boards)
            OR c.thread_id IN (SELECT entity_id FROM elix_demo_entities))
            AND NOT EXISTS (SELECT 1 FROM elix_demo_entities d
              WHERE d.author_did = c.author_did AND d.entity_type = c.entity_type AND d.entity_id = c.entity_id)
        ) OR EXISTS (SELECT 1 FROM staged_drafts WHERE board_id IN (SELECT hosted_board_id FROM elix_demo_boards))
          OR EXISTS (SELECT 1 FROM forum_host_deliberations WHERE hosted_board_id IN (SELECT hosted_board_id FROM elix_demo_boards))
          OR EXISTS (SELECT 1 FROM forum_host_poll_votes WHERE hosted_board_id IN (SELECT hosted_board_id FROM elix_demo_boards))
          OR EXISTS (SELECT 1 FROM forum_host_announcements WHERE hosted_board_id IN (SELECT hosted_board_id FROM elix_demo_boards))
          OR EXISTS (SELECT 1 FROM forum_host_moderation_actions WHERE board_id IN (SELECT hosted_board_id FROM elix_demo_boards))
        THEN RAISE EXCEPTION 'demo_cleanup_contains_non_demo_activity'; END IF;
      END $$
      """,
      """
      DELETE FROM hosted_contents c USING elix_demo_entities d
      WHERE c.author_did = d.author_did AND c.entity_type = d.entity_type AND c.entity_id = d.entity_id
      """,
      """
      DELETE FROM read_feed_items c USING elix_demo_entities d
      WHERE c.author_did = d.author_did AND c.entity_type = d.entity_type AND c.entity_id = d.entity_id
      """,
      """
      DELETE FROM ops c USING elix_demo_entities d
      WHERE c.author_did = d.author_did AND c.entity_type = d.entity_type AND c.entity_id = d.entity_id
      """,
      # Reports deliberately have no board FK: preserve historical reports verbatim
      # even when an empty default board is removed. They are not content to delete.
      "DELETE FROM forum_host_boards WHERE hosted_board_id IN (SELECT hosted_board_id FROM elix_demo_boards)",
      """
      DELETE FROM forum_host_accepted_intents WHERE intent_id IN (#{intent_ids})
        AND author_did IN (SELECT did FROM hosted_accounts WHERE handle = 'elix_plaza_host')
      """,
      "DROP TABLE elix_demo_entities, elix_demo_boards",
      "DROP FUNCTION pg_temp.elix_demo_payload(text)"
    ]
  end
end
