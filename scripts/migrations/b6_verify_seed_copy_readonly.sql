-- B6 verification only. Read-only; requires approval before running on production.
-- Output contains only aggregate counts and public board slugs.
BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY;
SET LOCAL statement_timeout = '10s';

WITH old_boards(description) AS (
  VALUES
    ('公共政策、社會新聞與在地時事深度討論（Lv.2 強驗證真人專區，防網軍帶風向）。'),
    ('軟體開發、AI、資安、系統架構與開源專案交流（Lv.1 一般真人版）。'),
    ('台股、美股、ETF、總體經濟與資產配置交流（Lv.2 強驗證真人專區，防詐騙群組）。'),
    ('手機、電腦硬體、生產力工具、電信資費與日常消費情報（Lv.1 一般真人版）。'),
    ('公共議題的長對話。這個板要求真人驗證才能發文 — 沒有機器人，沒有網軍。')
),
matched AS (
  SELECT b.slug,
         CASE
           WHEN b.content_visibility = 'public'
            AND b.access_policy ->> 'discovery' = 'public'
            AND b.access_policy -> 'read' ->> 'requirement' = 'public'
           THEN b.slug
           ELSE NULL
         END AS public_slug
  FROM forum_host_boards b
  JOIN old_boards o ON b.description COLLATE "C" = o.description COLLATE "C"
),
result AS (
  SELECT 'total' AS result_type, count(*) AS matching_count, NULL::text AS board_slug
  FROM matched
  UNION ALL
  SELECT CASE WHEN public_slug IS NULL THEN 'non_public_boards' ELSE 'board' END,
         count(*), public_slug::text
  FROM matched
  GROUP BY public_slug
)
SELECT result_type, matching_count, board_slug
FROM result
ORDER BY CASE WHEN result_type = 'total' THEN 0 ELSE 1 END, board_slug;

COMMIT;
