# 從 mesh-feed 產生審議題草稿

[ND10](../../docs/superpowers/todos/2026-12-23-elix-news-deliberation.md#nd10-pipeline) 的本機 CLI。編輯選事件、設定公共選擇與授權來源，Apple Foundation Models 產生繁中提案。成功只寫入本機 SQLite 的 `needs_review`，沒有發布、投票、通知或連線至 Elix 資料庫的程式。

## 安裝與測試

在本目錄執行。Node 22.13+，實機生成另需能使用 Apple Intelligence 的 macOS 26+、Swift 與 FoundationModels SDK。若模型不可用，生成會失敗，不會切換雲端服務。

```sh
umask 077
mkdir -p .private
npm ci --ignore-scripts
npm test
swiftc -parse-as-library LocalDraft.swift -o .private/local-draft
export ND_MODEL="$PWD/.private/local-draft"
export ND_STORE="$PWD/.private/staging.sqlite"
ND_TEST_MODEL="$ND_MODEL" npm test
```

一般測試使用合成標題與假模型。指定 ND_TEST_MODEL 時另以真實模型跑夜間公車案例，輸出文字會隨系統模型版本變動。

## 一次建題

從安全環境注入 `MESH_API_URL`（僅 HTTPS origin 或本機 http://127.0.0.1 加埠號，無尾斜線）、`MESH_TOKEN`（唯讀 bearer token）。只用可信任的本機執行檔。每個 origin 使用獨立的 ND_STORE，禁止把密鑰、真實政策檔、草稿或資料庫提交至 Git。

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
- `allow_local_titles` 僅在確認所列來源和爭點可用於本機推論後改為 true。API 中 link 或 excerpt 權限本身不代表 AI 處理許可。

```sh
node cli.mjs generate .private/new-policy.json
```

輸出 JSON 含原始標題和連結，只供私下審查。模型只收到爭點及代號化標題。context 由執行端按引用代號逐字組裝。證據包保留原網址、來源、文章 ID、版本和期限。model_version 記錄系統版本及執行檔摘要，無法識別 Apple 未公開的權重版本。

## 重跑及限制

- sync 按頁提交事件狀態與游標，410 時失效舊草稿並重建。generate 先同步再建題，寫回前重讀同版證據。停用模型時仍可單跑 sync。沒有常駐排程，撤稿、合併、修訂與過期要等同步才清空失效草稿。匯出的靜態檔不會自動撤除，須另行清理。審查前應重跑 generate 確認仍可取得有效結果。
- 僅檢查 attention 排名前 100 的候選，至少四個媒體集團，排除 limited_sources。對授權清單再數一次集團，依 URL、轉載群組與集團去重，選 2 至 10 個標題。榜單消失會停止生成，不推論為撤稿。
- 每次一題，每個 SQLite 檔每日 UTC 上限 12 次，每任務每版最多兩次嘗試。輸入上限 6,000 bytes，輸出 1,000 tokens，逾時 90 秒。重跑同板同爭點同證據沿用草稿。遇版本衝突請重新核對來源，不能直接沿用舊草稿。
- [Schema](draft.mjs) 約束欄位與引用。程式檢查數字、引文、重複句與常見注入等模式。仍須由主持人核對事實、敏感內容、替代方案、偏見與語意重複。尚未接上正式的批次完成訊號、主持人介面或發文流程。

## Constitution Review

只接受授權的公開標題和編輯選定的公共爭點。禁止向模型傳入帳號、憑證、私人內容或票。沿用 consensus_v1 格式上限，無權變更簽署、授權、統計或排名。正式部署的隔離和人工審核仍依 PRD §9 與 ND11 驗收。
