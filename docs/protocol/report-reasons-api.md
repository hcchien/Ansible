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

## POST /api/v3/safety/reports

需要 `Authorization: Bearer <hosted session>` 與 `Content-Type: application/json`。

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
新類別可搭配現有任一目標類型，不必更換 endpoint。

- 201：建立案件，回應 `{"event": {...}}`，`event.reason_code` 原樣回傳代號，`status` 為 `open`。
- 200：同一檢舉者對相同事件類型與目標已有未結案案件，回傳原案件，不更新原本的原因。
- 422：未知或缺少原因時回傳 `{"error":"invalid_reason_code"}`。
- 429：沿用原本的檢舉限流，回傳 `report_rate_limited`。

收件收據不包含私人 `note`；只有授權管理員能在案件中讀取。

## P12 案件

- `GET /api/v3/safety/cases` 與 `GET /api/v3/safety/cases?view=history`：`cases[].reason_code` 原樣回傳代號。
- `POST /api/v3/safety/decisions`：決策中的 `reason`仍是管理員填寫的內部自由文字。`decision` 為 `remove` 時，`public_reason` 可使用上述任一代號，且需要看板管理員權限。

```json
{
  "id": 123,
  "decision": "remove",
  "reason": "管理員查核後的內部說明",
  "public_reason": "suspected_misinformation"
}
```

同一組代號也適用於看板檢舉 `POST /api/v1/forum-host/reports`、`POST /api/v1/forum-host/web/reports`、簽章的 `POST /api/v1/safety/reports`，以及管理員手動建立的看板處置。審議（consensus）使用另一組原因碼，不受影響。

## 相容性與儲存

舊客戶端可繼續使用原有代號與 payload。沒有任何回應列舉完整的 `ReportReason` 清單；
`moderation_policy.reason_codes` 是另一組舊版看板政策中繼資料，維持不變。
用戶端讀取原因時應保留原字串，遇到不認得的代號時顯示通用文字或原始代號。

資料庫的 `safety_events.reason_code`、`forum_host_reports.reason_code` 與
`forum_host_moderation_actions.reason_code` 都是未限制列舉值的字串欄位，原本就能儲存新代號，因此不需要 migration。

檢舉只會建立待審案件並通知管理員，不會自動移除內容、鎖定討論、凍結帳號或變更信任等級。只有授權人員明確做出的處置才會產生效果。
