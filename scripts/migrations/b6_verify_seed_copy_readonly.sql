-- B6 verification only. Read-only; requires approval before running on production.
-- Output contains only aggregate counts and public board slugs.
BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY;
SET LOCAL statement_timeout = '10s';

WITH old_boards(seed_key, description) AS (
  VALUES
    ('tw-current-affairs', '公共政策、社會新聞與在地時事深度討論（Lv.2 強驗證真人專區，防網軍帶風向）。'),
    ('tech-engineering', '軟體開發、AI、資安、系統架構與開源專案交流（Lv.1 一般真人版）。'),
    ('finance-investing', '台股、美股、ETF、總體經濟與資產配置交流（Lv.2 強驗證真人專區，防詐騙群組）。'),
    ('digital-life', '手機、電腦硬體、生產力工具、電信資費與日常消費情報（Lv.1 一般真人版）。')
),
matched AS (
  SELECT b.slug
  FROM old_boards o
  JOIN forum_host_accepted_intents i ON i.intent_id = 'v3_seed_board_' || o.seed_key
  JOIN forum_host_boards b ON b.hosted_board_id = i.result_id
  JOIN hosted_accounts a ON a.did = i.author_did
  JOIN hosted_contents c ON c.author_did = a.did AND c.board_id = i.result_id
  WHERE i.action = 'create_board' AND i.result_kind = 'forum_host_board'
    AND a.handle = 'elix_plaza_host' AND a.auth_method = 'passkey'
    AND c.entity_type = 'thread' AND c.entity_id = 'thr_v3_seed_' || o.seed_key
    AND c.sig_verified AND NOT c.deleted
    AND b.content_visibility = 'public' AND b.access_policy ->> 'discovery' = 'public'
    AND b.access_policy -> 'read' ->> 'requirement' = 'public'
    AND b.description COLLATE "C" = o.description COLLATE "C"
)
SELECT 'total' AS result_type, count(*) AS matching_count, NULL::text AS board_slug FROM matched
UNION ALL
SELECT 'board', 1, slug FROM matched
ORDER BY result_type DESC, board_slug;

COMMIT;
