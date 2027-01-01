# 檢舉原因 API 規格

來源：`ansible_relay/phoenix/lib/ansible_relay/forum_host/report_reason.ex`。
Web 與 Flutter 送出 `reason_code` 時，必須使用下列代號。標籤由各用戶端自行翻譯。

| reason_code | 建議中文標籤 | note |
|---|---|---|
| `spam` | 垃圾訊息 | 選填 |
| `harassment` | 騷擾或攻擊 | 選填 |
| `illegal_content` | 不法內容 | 選填 |
| `off_topic` | 離題 | 選填 |
| `impersonation` | 冒充他人 | 選填 |
| `suspected_misinformation` | 疑似假資訊 | 選填 |
| `suspected_automated_or_ai_account` | 疑似自動化或 AI 帳號 | 選填 |
| `other` | 其他 | 必填，不可只有空白 |

兩個新類別只代表使用者提出的疑慮，不代表已確認的事實。

## Constitution Review

使用者主動送出檢舉，Relay 由登入工作階段辨識帳號，舊版簽章入口維持原有驗證。兩個「疑似」類別及檢舉備註只供私下審查。公開處置必須另選理由並留下紀錄。檢舉不要求額外身分證明，不改變信任等級、排序、公開閱讀權限或外部主機規則。

## POST /api/v3/safety/reports

原生 App 使用 `Authorization: Bearer <hosted session>` 與 `Content-Type: application/json`。
Web 使用同一個 endpoint 和相同 payload，改帶登入 cookie：

```javascript
const response = await fetch("/api/v3/safety/reports", {
  method: "POST",
  credentials: "same-origin",
  headers: { "Content-Type": "application/json" },
  body: JSON.stringify({
    event_type: "report_content",
    entity_type: "thread",
    entity_id: "safety-target",
    reason_code: "suspected_misinformation"
  })
});
```

瀏覽器會自動送出 `Cookie: elix_session=…` 與 `Origin`。Cookie 寫入必須帶有 `web_allowed_origins` 允許的 `Origin`，否則回傳 403 `{"error":"invalid_origin"}`；缺少 Origin 也會拒絕。Cookie 寫入僅接受 `application/json`。
選擇擴充現有 endpoint，是為了讓 Web 和 App 使用同一份契約；既有 Bearer 請求不需要 Origin。沒有新增路徑，現有同源 Web proxy 已會轉送 `/api/`。若請求帶有無效的 Authorization header，不會改用 cookie。

```json
{
  "event_type": "report_content",
  "entity_type": "thread",
  "entity_id": "safety-target",
  "reason_code": "suspected_misinformation"
}
```

檢舉帳號時，指定該帳號已公開的 profile：

```json
{
  "event_type": "report_content",
  "entity_type": "profile",
  "entity_id": "<account DID>",
  "reason_code": "suspected_automated_or_ai_account",
  "note": "補充說明（選填）"
}
```

`event_type` 仍為 `report_content` 或 `block_user`。V3 `note` 最多 2,000 字。
伺服器自行判定檢舉者與被檢舉者，不接受 client 傳入身分欄位。
除下列限制外，新類別可搭配現有任一目標類型。
對 `profile`（以及舊版簽章入口的 `user`）送出 `suspected_misinformation`，會回傳 422 `{"error":"invalid_reason_code"}`。疑似假資訊應針對特定內容檢舉。

- 201：建立案件，回應 `{"event": {...}}`，`event.reason_code` 原樣回傳代號，`status` 為 `open`。`event.reviewer` 表示實際處理佇列。
- 200：同一檢舉者對相同目標、相同 `reason_code` 已有未結案案件，回傳原案件，不覆寫原本的說明。P12 仍區分 `report_content` 與 `block_user`。不同類別會建立另一筆案件。結案後可再次檢舉。
- 422：未知或缺少原因時回傳 `{"error":"invalid_reason_code"}`。
- 429：沿用原本的檢舉限流，回傳 `report_rate_limited`。

收件收據不包含私人 `note`；只有授權管理員能在案件中讀取。

## 分流與 reviewer

所有檢舉收據，以及 `GET /api/v3/safety/cases`、`GET /api/v1/forum-host/web/moderation/reports` 的列表項目，都會新增 `reviewer`：

- `platform`：P12 平台安全案件（`safety_events`）
- `board`：看板檢舉（`forum_host_reports`）

分流集中在 `AnsibleRelay.ReportRouting`，可用 application env `:report_routing` 調整。預設兩個新類別不論從哪個入口送出，都交給平台；原有六類維持原本入口的佇列。變更設定不會移動既有案件，回應永遠依案件實際所在的佇列回傳 `reviewer`。

若將類別改設為 `board`，平台入口收到的一般內容檢舉會轉給看板；profile、留言、murmur、note，以及 `block_user` 沒有對應的看板檢舉形式，仍留在平台。

兩個舊版看板入口 `POST /api/v1/forum-host/reports` 和 `POST /api/v1/forum-host/web/reports` 都套用此分流，並保留原有的 `{"report": {...}}` 外層格式。用 Web cookie 從看板入口送出轉交平台的新類別時，同樣必須帶允許的 Origin。轉交平台的檢舉仍適用平台的目標、自我檢舉與說明長度限制。兩個佇列的 `id` 各自獨立，用戶端應以 `reviewer` 加 `id` 辨識案件。

## P12 案件

- `GET /api/v3/safety/cases` 與 `GET /api/v3/safety/cases?view=history`：`cases[].reason_code` 原樣回傳代號，`cases[].reviewer` 為 `platform`。
- `POST /api/v3/safety/decisions`：決策中的 `reason`仍是管理員填寫的內部自由文字。`decision` 為 `remove` 時，`public_reason` 僅接受 spam、harassment、illegal_content、off_topic、impersonation 或 other，且需要看板管理員權限。兩種「疑似」代號僅供私下檢舉，直接用於處置會回傳 422，案件維持開啟。

```json
{
  "id": 123,
  "decision": "remove",
  "reason": "管理員查核後的內部說明",
  "public_reason": "spam"
}
```

完整的檢舉代號適用於看板檢舉 `POST /api/v1/forum-host/reports`、`POST /api/v1/forum-host/web/reports`、簽章的 `POST /api/v1/safety/reports`。所有看板處置都必須另選公開理由。審議（consensus）使用另一組原因碼，不受影響。

## 相容性與儲存

舊客戶端可繼續使用原有代號與 payload。沒有任何回應列舉完整的 `ReportReason` 清單；
`moderation_policy.reason_codes` 是另一組舊版看板政策中繼資料，維持不變。
用戶端讀取原因時應保留原字串，遇到不認得的代號時顯示通用文字或原始代號。

資料庫的原因欄位是字串，新增類別本身不需要改欄位。
Migration `20261230233000_deduplicate_reports_by_reason` 將 `safety_events` 和 `forum_host_reports` 的未結案唯一索引擴充為包含 `reason_code`，既有資料不受影響。部署新版 Relay 前須先執行此 migration。
回滾時若同一人對同一目標仍有多個不同類別的未結案案件，migration 會中止並保留所有資料；須先處理這些案件才能回滾。

檢舉只會建立待審案件並通知管理員，不會自動移除內容、鎖定討論、凍結帳號或變更信任等級。只有授權人員明確做出的處置才會產生效果。
