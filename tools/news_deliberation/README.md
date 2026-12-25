# 從 mesh-feed 產生審議題草稿

## 正式自動流程

Elix 專案 elix-498805，區域 asia-east1。Cloud Scheduler 的 mesh-feed-batch 按台北時間每日 00、04、08、12、16、20 點以 OAuth POST 空物件到 elix-nd-after-batch 的 executions。工作流程使用 [workflow.yaml](workflow.yaml)，等待 mesh-feed-batch 唯一任務成功後才帶該次 execution 名稱啟動 elix-nd-pipeline。直接手動跑 batch 不會連帶建題。RSS fetch 維持獨立排程。

1. [job.mjs](job.mjs) 用 Cloud Run 身分和獨立 API token 存取私有 mesh-feed-api。新聞服務用 mesh_api_job 經 mesh_reader 讀投影。建題程式沒有新聞資料庫登入資料。
2. [automatic.mjs](automatic.mjs) 先失效過期、修訂、撤回與合併的舊稿，再提交游標。讀 attention 前 25 個候選，至少四家媒體，排除 limited_sources。以 [來源白名單](sources.json) 核對集團、時效和授權。去重後至少兩個標題須命中政策詞，跳過常見個案及傷亡詞。此為試行規則，可能漏題或誤選。授權期滿須重新核准，API 若回報 pending expiry 須先在新聞端處理到期來源。
3. 直接呼叫 Vertex AI 全球端點 Gemini 3.5 Flash。只提供政策選題指示和授權標題，以兩個來源代號組裝背景。同一次請求會為兩篇引用各生成一則報導焦點，僅依該篇標題整理。每次 batch 最多兩次，每個事件版本最多兩次，每台北日最多十二次。以 PostgreSQL advisory lock 排除並行，平台自動重試為零。
4. 以封閉 Schema、來源代號、數字及文字規則驗證後，重讀事件與證據，僅寫入 ansible_relay_prod 的 editorial.drafts。以事件、證據指紋、同名標題與立場文字去重。公開議題庫語意去重仍未串接。來源不變的待審稿不重送。推論失敗記在 editorial.attempts，該批建題 Job 回報失敗。

### 報導焦點

`tw-gemini-2` 的 `source_focus` 每筆包含 `ref` 和 `focus`。代號須與引用一一對應，順序可不同。模型每篇最多 80 字，須與該篇標題有連續兩個漢字相同。字詞重合只能篩掉部分無關輸出，主持人仍須核對是否曲解標題、增添事實或臆測媒體立場。

主持人可在 Web 修改每篇焦點（最多 160 字）、儲存、預覽並核准。舊草稿可手動補填。Relay 重新驗證文章後按代號取回標題及網址，只有核准的焦點會進入公開的 `source_references[].viewpoint`。不回填已發布的舊題。

先更新 Relay，再更新 Web 和建題 Job。App 需重新打包才會顯示新文案。私有草稿與審核紀錄沿用 JSONB，不需資料庫 migration。

### 部署與維護

- [migration.sql](migration.sql) 已由非登入角色 elix_nd_owner 一次性執行。專用登入 elix_nd_writer 僅獲 editorial 資料表必要權限，不具正式建題、投票或操作身份的授權。既有 PUBLIC CONNECT 例外保留。
- 使用 bash build-pipeline.sh 從白名單建置。成功後將 elix-nd-pipeline 更新到新 digest。Job 使用 elix-nd-writer 服務帳號，連接 elix-dev Cloud SQL socket，PGPASSWORD 和 MESH_TOKEN 來自 elix-nd-writer-password 與 mesh-feed-api-token，MESH_API_URL 指向私有服務。無須本地電腦、SQLite 或暫存桶傳遞推論內容。
- 工作流程身分 elix-nd-flow 可啟動 batch、帶覆寫啟動建題 Job，並讀取兩者執行結果。Scheduler 只需建立 workflow execution。排程送出成功後仍要檢查工作流程最終狀態。測試請從 Scheduler 手動執行同一項，避免另建排程。
- 如需停用建題並保留 batch，將既有排程的 OAuth POST 目標復原至 https://run.googleapis.com/v2/projects/elix-498805/locations/asia-east1/jobs/mesh-feed-batch:run 。停用期間留意撤稿清理也會停止。審閱時只取 state 為 needs_review 且 expires_at 大於 now() 的資料，發布前仍須重新核實。禁止直接複製草稿至公開表。

## 手動試驗工具

[ND10](../../docs/superpowers/todos/2026-12-23-elix-news-deliberation.md#nd10-pipeline) 早期 CLI 另保留獨立 SQLite 和 elix-nd-gemini Job，與上述正式流程分開。下列操作只適用於手動試驗。

## 安裝與測試

在本目錄使用 Node 22.13+ 與已登入的 gcloud。離線測試用合成資料及假回應，不呼叫付費服務。

```sh
umask 077
mkdir -p .private
npm ci --ignore-scripts
npm test
export ND_STORE="$PWD/.private/gemini.sqlite"
```

## 雲端推論邊界

- Elix 專案 elix-498805、asia-east1 的 elix-nd-gemini Job 一次處理一題。只把爭點及代號化標題送給 Gemini。私有桶 elix-498805-nd-private 的 input/ 同時包含到期時間、模型與提示版本。output/ 存結構化回應。物件設定滿一天後由生命週期規則非同步刪除。
- Job 專用身分可讀 input/、建立 output/、呼叫模型，無資料庫密碼或 mesh API token。啟動者須可寫 input/、讀 output/、覆寫 Job 執行環境並等候完成。只允許受信任的編輯操作。使用 CLI 產生 ND_REQUEST，請勿直接執行無參數 Job。
- cloudbuild.yaml 僅建置映像。更新程式後仍需將 Job 切到新 digest。建置上下文只包含 Dockerfile、cloudbuild.yaml、worker.mjs、gemini.mjs 和 feed.mjs。沒有自動觸發或定時建題。
- 暫時 API 的簽章金鑰輪換會令舊游標失效並回傳 400。正式使用應保持簽章穩定。重建時核對舊任務與用量再切換資料庫，避免重複建題。

## 一次建題

從安全環境注入 `MESH_API_URL`（僅 HTTPS origin 或本機 http://127.0.0.1 加埠號，無尾斜線）、`MESH_TOKEN`（唯讀 bearer token）。每個 origin 使用獨立的 ND_STORE，禁止把密鑰、真實政策檔、草稿或資料庫提交至 Git。

```sh
node cli.mjs sync
node cli.mjs list
# 將 list 選出的 event_id 放入 EVENT_ID
node cli.mjs prepare "$EVENT_ID" > .private/new-policy.json
```

核對事件是否涉及可討論的公共選擇。排除個人八卦、單純真偽查證和敏感個資。編輯範本，保留原始 event、revision 與已獲准的來源 id、group，刪除未獲准來源。填寫以下欄位。

- `board` 為本機看板代號，例如 pilot。英文字母小寫開頭，允許數字、底線和連字號。
- `topic` 為具體爭點，例如「市府應如何試辦夜間公車」。假設措施應標明為提案。
- `existing` 為同板既有題的公開 title 與 anchor_text 物件陣列。空陣列表示沒有提供既有題。只做正規化後的文字比對，未連接線上題庫。
- `allow_gemini_titles` 僅在確認所列來源和爭點可傳送到 Gemini 全球端點後改為 true。API 中 link 或 excerpt 權限本身不代表 AI 處理許可。

```sh
node cli.mjs generate .private/new-policy.json
```

輸出 JSON 含原始標題和連結，只供私下審查。模型只收到爭點及代號化標題。context 由執行端按引用代號逐字組裝。證據包保留原網址、來源、文章 ID、版本和期限。model_version 記錄 Gemini 模型 ID。

## 重跑及限制

- sync 按頁提交事件狀態與游標，410 時失效舊草稿並重建。generate 先同步再建題，寫回前重讀同版證據。停用模型時仍可單跑 sync。沒有常駐排程，撤稿、合併、修訂與過期要等同步才清空失效草稿。匯出的靜態檔不會自動撤除，須另行清理。審查前應重跑 generate 確認仍可取得有效結果。
- 僅檢查 attention 排名前 100 的候選，至少四個媒體集團，排除 limited_sources。對授權清單再數一次集團，依 URL、轉載群組與集團去重，選 2 至 10 個標題。榜單消失會停止生成，不推論為撤稿。
- 每次一題，每個 SQLite 檔每日 UTC 上限 12 次，每任務每版最多兩次嘗試。輸入上限 6,000 bytes，輸出 2,048 tokens，逾時 90 秒。重跑同板同爭點同證據沿用草稿。遇版本衝突請重新核對來源，不能直接沿用舊草稿。
- [Schema](draft.mjs) 約束欄位與引用。程式檢查數字、引文、重複句與常見注入等模式。仍須由主持人核對事實、敏感內容、替代方案、偏見與語意重複。尚未接上正式的批次完成訊號、主持人介面或發文流程。

## Constitution Review

只接受授權的公開標題和編輯選定的公共爭點。禁止向模型傳入帳號、憑證、私人內容或票。沿用 consensus_v1 格式上限，無權變更簽署、授權、統計或排名。正式部署的隔離和人工審核仍依 PRD §9 與 ND11 驗收。

## ND11 主持人審核

正式入口為 [公共審議](https://elix.cool/deliberations) 的 [主持人審核](https://elix.cool/deliberations/review)。公開目錄不含待審資料。公共審議以 elix:public 作為獨立儲存範圍，未建立論壇看板。公開閱讀免登入，參與至少 Lv.1。只有符合資格並列入 PUBLIC_DELIBERATION_HOSTS 的託管帳號可以審稿、發起議題及管理公共審議。一般看板權限不繼承。

- 來源連結由後端固定。左欄列出公開引用、其他報導、AI 原稿、疑點和與本板共用來源或標題相符的既有議題。右欄可編輯標題、問題、背景、立場題及 3 至 10 句陳述。內容可先儲存，截止時間在發布時設定，預設 14 天，最多 90 天。
- 拒絕須填寫內部原因，同一事件編號的所有版本都退出清單。已公開的事件不再進入清單。審定時需確認公開預覽與帳號，模型取捨、疑點、內部紀錄和未引用文章不會自動公開。
- Relay 在同一交易內鎖定事件、核對版本與來源、以主持人身份簽署並建立 consensus_v1 議題、寫入決定。公開資料標記 AI 協作與主持人名稱，僅允許安全彙總。編輯及決定歷史在 consensus_draft_reviews，原始 editorial.drafts 由新聞工作流程管理。查詢待審清單請使用主持人 API，單看原始稿件狀態無法判斷是否已處理。

### 上線設定

1. 在與 editorial.drafts 相同的 Relay 資料庫依序執行 Ecto migration 20261223000000 和 20261225000000。Relay 需要 editorial schema 的 USAGE、drafts 的 SELECT 與供 FOR SHARE 使用的單欄 UPDATE 權限（例如 created_at）。建題 Job 不需要審核表寫入權。
2. 正式 Relay 設定 PUBLIC_DELIBERATIONS=1、CONSENSUS_EDITORIAL_BOARD=elix:public 和 PUBLIC_DELIBERATION_HOSTS（以逗號分隔的固定帳號 UUID，勿使用可更名的 handle）。保留原 CONSENSUS_BOARDS。使用專用穩定 CONSENSUS_INDEX_KEY，維持 V3 登入來源及公開網址設定。前端啟用 ELIX_DISCUSSION_PILOTS。既有看板的審議功能另行設定。
3. Relay 的 EDITORIAL_MESH_URL 設為 mesh-feed-api 的 HTTPS Cloud Run origin，EDITORIAL_MESH_TOKEN 由 mesh-feed-api-token 注入。Relay 執行身分須可呼叫該私有服務。核准時使用 metadata identity token，重新查驗文章、授權、四家媒體及事件版本。失敗即不發布。
4. CONSENSUS_STATS_URL 為私有 elix-topic-stats 的 Cloud Run HTTPS origin。Relay 使用 IAM identity token 呼叫 /stats，常駐執行統計時鐘。統計身分只需專用桶的物件讀取、建立、刪除和專用 Cloud KMS 金鑰的加解密權限。每題密鑰以題號作為附加驗證資料，桶內只存密文，停用版本與軟刪除。既有題目到期清除前須保留統計程序、金鑰與時鐘。統計服務不注入 Relay DB 和索引金鑰。測試仍使用本機 Unix socket。
5. 部署 Relay 和 Web 後先驗證訪客無法讀稿。停用時移除 CONSENSUS_EDITORIAL_BOARD，保留歷史與已發布議題。


### 自動建題去重

先部署 Relay migration 20261225000000，再部署 Relay、Web 與 elix-nd-pipeline。確認 elix_nd_writer 可以 SELECT public.closed_editorial_events 且無法 SELECT consensus_draft_reviews。若後建角色，須由檢視表擁有者另行授予前者的 SELECT。回滾時先切回舊 Job 和 Relay，再移除檢視表。

- 拒絕與發布沿用原始審核紀錄，跨版本排除同一事件。建題時在候選篩選、預留模型用量、寫稿時檢查。未取得檢視表權限會停止建題。
- 同輪及近 72 小時尚有效的草稿，用各自至少兩家媒體標題共同出現的連續八個漢字比對。命中就先跳過後一事件，不合併新聞、不改寫拒絕紀錄。這是文字比對，仍可能漏掉改寫或誤判共用長詞的不同事件。失效稿不保留內文供跨事件比對。
- 日誌 closed 和 similar 分別計算掃描時已結案、標題相似而跳過的候選，兩者均包含於 skipped。
