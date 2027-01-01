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

## B1c：私密補充欄位、審查期限與公開理由

### source_url 與 signals

\`POST /api/v3/safety/reports\`（Bearer 或 Web cookie）可選填兩個私密欄位。舊版簽章入口 \`POST /api/v1/safety/reports\` 與看板入口 \`POST /api/v1/forum-host/reports\`、\`POST /api/v1/forum-host/web/reports\` 也接受相同欄位；簽章入口的欄位放在已簽章的 \`report\` 物件內，因此包含在簽章範圍中。

| 欄位 | 適用類別 | 限制 |
|---|---|---|
| \`source_url\` | 僅 \`suspected_misinformation\` | 選填，單一字串，去除前後空白後最多 2,048 字元，只接受 \`http://\` 或 \`https://\` 且須有主機名稱。伺服器只做格式檢查，不會擷取或連線該網址。 |
| \`signals\` | 兩個新類別 | 選填，字串陣列。每個類別只接受自己的代碼，數量上限為該類別的代碼數；重複代碼會去除，並依下表順序儲存。 |

signals 代碼（U3 chips）：

| reason_code | signals |
|---|---|
| \`suspected_misinformation\` | \`inaccurate\`（與事實不符）、\`outdated\`（過時資訊）、\`misleading\`（斷章取義或誤導）、\`unsourced\`（缺少來源依據） |
| \`suspected_automated_or_ai_account\` | \`high_frequency\`、\`repeated_content\`、\`irrelevant_replies\`、\`similar_across_accounts\`、\`external_link_flood\`、\`appears_automated\` |

\`\`\`json
{
  "event_type": "report_content",
  "entity_type": "thread",
  "entity_id": "safety-target",
  "reason_code": "suspected_misinformation",
  "source_url": "https://example.org/fact-check",
  "signals": ["inaccurate", "unsourced"],
  "note": "哪一部分有疑問（選填）"
}
\`\`\`

- 未提供、\`null\` 或空字串／空陣列都視為未填，舊客戶端不受影響。
- \`source_url\` 格式錯誤、超過長度，或用在疑似假資訊以外的類別：422 \`{"error":"invalid_source_url"}\`。
- \`signals\` 不是陣列、含未知代碼、含其他類別的代碼、用在舊類別，或數量超過上限：422 \`{"error":"invalid_signals"}\`。
- 收據（201／200）不包含 \`source_url\`、\`signals\` 或 \`due_at\`。重複檢舉回傳原案件，不覆寫原本的補充資料。
- 這兩個欄位只出現在審查端列表：\`GET /api/v3/safety/cases\` 的平台案件；若設定把類別改送到看板，則只出現在 \`GET /api/v1/forum-host/web/moderation/reports\` 的看板管理列表，且只在有填寫時出現。公開 API、公開處置狀態與通知都不包含它們。

### due_at 與 overdue

- 每筆平台案件與看板檢舉在建立時設定 \`due_at\` = 建立時間 + 7 天。天數可用 application env \`:report_case_due_days\` 調整（正整數，預設 7），只影響之後建立的案件。
- \`GET /api/v3/safety/cases\`（含 \`view=history\`）的每個案件新增 \`due_at\`、\`overdue\`、\`source_url\`、\`signals\`；回應外層新增 \`overdue\`，為目前逾期的未結案平台案件總數。
- \`overdue\` 只在案件仍為 \`open\` 且目前時間晚於 \`due_at\` 時為 \`true\`；已結案的案件一律為 \`false\`。
- 可用 \`?overdue=true\` 或 \`?overdue=false\` 篩選；其他值回傳 422。排序維持原本的 id 順序與 \`after\` 游標。由於期限固定，未結案列表依 id 由舊到新排列時，逾期案件自然排在前面。
- 看板管理列表 \`GET /api/v1/forum-host/web/moderation/reports\` 的每個項目新增 \`due_at\` 與 \`overdue\`。檢舉收據不變。
- 逾期告警沿用 P12 既有的管理員通知：平台管理員呼叫 \`GET /api/v3/notifications\` 時，除了原本的 \`safety_open\`，另回傳 \`safety_overdue\`（逾期未結案數）。非管理員不會看到這兩個欄位。
- 另外，管理員讀取通知或案件列表時，若有逾期案件，Relay 會寫入 \`ELIX_SAFETY_CASE_OVERDUE count=N\` 警告日誌，每個節點最多每小時一次，只含數量。注意：正式站既有的 Cloud Monitoring 告警只比對 \`ELIX_SAFETY_REPORT_RECEIVED\`，不會因這行日誌寄信；要寄信須另行新增告警條件。 B1d 起，這行日誌也由定時檢查寫入，並包含平台與看板的合計，見下方「定時逾期檢查（B1d）」。

\`\`\`json
{
  "open": 3,
  "overdue": 1,
  "history": false,
  "cases": [
    {
      "id": 123,
      "reason_code": "suspected_misinformation",
      "reviewer": "platform",
      "status": "open",
      "source_url": "https://example.org/fact-check",
      "signals": ["inaccurate"],
      "due_at": "2027-01-08T03:00:00.000000Z",
      "overdue": true
    }
  ]
}
\`\`\`

### 定時逾期檢查（B1d）

Relay 沒有使用 Oban 或 Quantum。監督樹中的 `AnsibleRelay.SafetyOverdueCheck`（GenServer）在啟動後立即非同步檢查一次，之後每隔設定的時間再檢查，加上 0 到最大 jitter 之間的隨機延遲。Maintenance mode 不會啟動這個程序。B1d 沒有新增 migration，但需要先執行 B1c 的 `20270101000000`。

| Application config `:safety_overdue_check` | 環境變數 | 預設值 |
| --- | --- | --- |
| `enabled` | `ELIX_SAFETY_OVERDUE_CHECK_ENABLED` | prod、dev 為 `true`；test 為 `false` |
| `interval_ms` | `ELIX_SAFETY_OVERDUE_CHECK_INTERVAL_MS` | `3600000`（1 小時） |
| `jitter_ms` | `ELIX_SAFETY_OVERDUE_CHECK_JITTER_MS` | `0`（不加 jitter） |

`interval_ms` 必須是正整數，`jitter_ms` 必須是非負整數，兩者相加不可超過 4,294,967,295。設定無效時只停用這個檢查並寫入 `ELIX_SAFETY_OVERDUE_CHECK_FAILED kind=invalid_config`。修改環境變數後需重新啟動或部署新 revision。關閉定時檢查不會關閉管理員觸發的日誌。

檢查沿用 B1c 的逾期定義：`status = open` 且 `due_at < now`。N 是 `safety_events` 與 `forum_host_reports` 兩類逾期案件的總和。只有 N > 0 才寫入 warning：

```text
ELIX_SAFETY_CASE_OVERDUE count=N platform=P board=B
```

日誌只含數量，不含 ID、DID、原因或內容。管理員讀取通知或案件列表時仍會觸發同一格式的日誌，兩種觸發共用每個節點每小時最多一次的限制；即使把檢查間隔設成少於一小時，日誌仍維持每小時一次。管理員 API 回應中的 `safety_overdue` 與 `overdue` 仍只代表平台案件。

資料庫錯誤、exception、exit 或 throw 會被捕捉，只寫入 `ELIX_SAFETY_OVERDUE_CHECK_FAILED kind=...`，下一次定時檢查會重試，不會讓 application 停止。

Cloud Run 的每個 instance 都會各自檢查並寫入日誌，重新啟動或部署時也會再檢查。告警條件應設為「1 小時內至少 1 筆符合的日誌」，重複日誌不影響告警。如果 Cloud Run 在沒有請求時限制 CPU 或縮減到 0 個 instance，定時檢查可能延後；需要準時執行時，請使用 always allocated CPU 與至少 1 個 instance。

#### Cloud Monitoring 告警

Relay 使用 Elixir 預設的純文字 Logger（`config/prod.exs` 只設定 level），因此日誌進入 Cloud Logging 的 `textPayload`，與既有的 `ELIX_SAFETY_REPORT_RECEIVED` 相同。Filter：

```text
resource.type="cloud_run_revision" AND resource.labels.service_name="ansible-relay-prod" AND textPayload:"ELIX_SAFETY_CASE_OVERDUE"
```

1. 在 Google Cloud console 選擇專案 `elix-498805`，開啟 Logs Explorer，貼上上述 filter 並執行。
2. 選擇 **Actions → Create log alert**，名稱填 `Elix overdue safety cases`。任何一筆符合的日誌就會觸發。
3. **Time between notifications** 設為 1 小時，自動關閉時間設為 1 小時。
4. 通知管道選擇既有的 **Elix UGC safety reports**（`projects/elix-498805/notificationChannels/15323359275553875187`），然後儲存。請另外建立新告警，不要修改既有的新檢舉告警。

或由 HC 自行在 repo 根目錄執行以下指令。只要案件仍逾期，通知可能每小時重複一次。

```sh
gcloud monitoring policies create --project=elix-498805 --policy-from-file=scripts/release/b1d-overdue/alert-policy.json
```

若要明確以 1 小時視窗統計，可改用 log-based counter metric，以同一個 filter 建立 metric，再建立 metric alert：跨 instance 加總、對齊期間 1 小時、條件 `sum > 0`（即至少 1 筆）。

### 檢舉人與審查結果

審查結案、駁回或移除內容時，不會對檢舉人送出任何推播、站內通知或電子郵件。Relay 沒有這類路徑；測試會在檢舉人註冊推播裝置後結案，確認沒有推播送出，且檢舉人的通知列表不變。

### Migration

\`20270101000000_add_report_details_and_due_at\` 在 \`safety_events\` 與 \`forum_host_reports\` 新增 \`source_url\`、\`signals\`、\`due_at\`，並把既有資料的 \`due_at\` 回填為 \`inserted_at\` + 7 天。可回滾，回滾只移除這三個欄位與索引，不刪除案件。部署新版 Relay 前須先執行。
