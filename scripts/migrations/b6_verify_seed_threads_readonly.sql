-- B6 supplemental read-only check for remaining current welcome threads.
BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY;
SET LOCAL statement_timeout = '10s';

WITH old_threads(title, content) AS (
  VALUES
    ('歡迎來到 Elix！沒有機器人、內容永遠屬於你的討論區', '這裡是完全開放看板（Lv.0），免驗證即可留言互動。準備好參與一般真人版或敏感議題專區時，再按需完成 20 秒門號或 60 秒護照 NFC 匿名認證即可。'),
    ('【置頂】台灣時事版開版說明：一證一號，理性對談', '本版採 Lv.2 強驗證真人門檻（晶片護照 NFC 去重，不存真實姓名與證件號碼），讓所有公共議題討論回到真實台灣公民的對話。'),
    ('', '歡迎分享實際工程案例、效能調校、架構取捨或開源工具推薦。本版為 Lv.1 實體門號去重真人版，拒絕 AI 洗版農場。'),
    ('', '本版採 Lv.2 一證一號門檻，大幅提高詐騙免洗帳號成本。歡迎分享財報拆解、資產配置邏輯與風險管理心得。'),
    ('', '分享真實使用心得，拒絕業配水軍洗評分！點擊上方「只看真人」即可過濾未驗證訪客留言。'),
    ('', '所有看板皆公開版主操作日誌（Audit Log），演算法提供純時間序與真人熱度切換。歡迎在此留下任何使用回饋！')
),
matched AS (
  SELECT c.publication_id,
         CASE
           WHEN c.visibility = 'public'
            AND b.content_visibility = 'public'
            AND b.access_policy ->> 'discovery' = 'public'
            AND b.access_policy -> 'read' ->> 'requirement' = 'public'
           THEN b.slug
           ELSE NULL
         END AS public_slug
  FROM hosted_contents c
  JOIN forum_host_boards b ON b.hosted_board_id = c.board_id
  JOIN forum_host_accepted_intents i ON i.result_id = b.hosted_board_id
    AND i.author_did = c.author_did AND i.action = 'create_board'
    AND i.result_kind = 'forum_host_board'
    AND i.intent_id = 'v3_seed_board_' || substr(c.entity_id, length('thr_v3_seed_') + 1)
  JOIN hosted_accounts a ON a.did = i.author_did
    AND a.handle = 'elix_plaza_host' AND a.auth_method = 'passkey'
  WHERE c.entity_type = 'thread' AND c.sig_verified AND starts_with(c.entity_id, 'thr_v3_seed_')
    AND c.deleted = false
    AND EXISTS (
      SELECT 1 FROM old_threads o
      WHERE (o.title <> '' AND (c.payload ->> 'title') COLLATE "C" = o.title COLLATE "C")
         OR (o.content <> '' AND (c.payload ->> 'content') COLLATE "C" = o.content COLLATE "C")
    )
),
result AS (
  SELECT 'total' AS result_type, count(*) AS matching_count, NULL::text AS board_slug
  FROM matched
  UNION ALL
  SELECT CASE WHEN public_slug IS NULL THEN 'non_public_or_missing_board' ELSE 'board' END,
         count(*), public_slug::text
  FROM matched
  GROUP BY public_slug
)
SELECT result_type, matching_count, board_slug
FROM result
ORDER BY CASE WHEN result_type = 'total' THEN 0 ELSE 1 END, board_slug;

COMMIT;
