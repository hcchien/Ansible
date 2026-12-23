# 從 mesh-feed 產生審議題草稿

[ND10](../../docs/superpowers/todos/2026-12-23-elix-news-deliberation.md#nd10-pipeline) 的建題 CLI。編輯選事件、設定公共選擇與授權來源，由 Cloud Run Job 透過 Vertex AI 全球端點呼叫 Gemini 3.5 Flash。CLI 只負責選題、同步、驗證和私有 SQLite 待審草稿，沒有本機模型或發布路徑。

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
