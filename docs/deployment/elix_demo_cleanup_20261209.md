# 範例資料清理與語系修正 — 2026-12-09

GCP：`elix-498805`／`asia-east1`。Core 程式版本：`f06b4269`。
前端 dev 版本：`9753dbd6`；prod 版本：`d0c736b7`（前端內容相同）。

## 清理結果

| 環境 | 移除範例文章 | 移除範例／預設看板 | 保留手動看板 |
| --- | --- | --- | --- |
| dev | 6 | 7（含 General） | 2026 九合一選舉、FIFA2026 |
| prod | 6 | 7（含 General） | 2026九合一大選、台灣的政黨政治、美股101 |

清理以範例作者、六個確切 thread ID 與看板建立 intent 辨識，未依標題批次刪除。
對應的 hosted content、舊 Op 與讀取索引一併移除。帳號、驗證資料與歷史檢舉紀錄保留。
手動看板 API 回應與清理前逐欄一致；兩個環境公開貼文清單均為空。
重複讀取看板清單後，General 及範例看板均未重新出現。

`ELIX_DEMO_SEED_ENABLED` 在非測試環境預設為 false；一般啟動或讀取不再建立 General。
顯式 V3 seeder 也必須開啟此旗標才允許執行。

## 語系

預設 fallback 原本即為 `zh-Hant`。本次修正固定的 HTML `lang="en"`，並改為讀取完整的
`navigator.languages` 偏好清單；初始 HTML 也依 `Accept-Language` 權重設定語系。
有效的網址 `?lang` 與已儲存的使用者選擇仍優先。
兩個公開網站均已驗證：中文請求回傳 `zh-Hant`，`?lang=en` 回傳 `en`。

## 已部署版本

所有下列 revision 均承接 100% 流量，無部署用暫時標籤。

| 環境／元件 | Revision | 成功的 Cloud Build |
| --- | --- | --- |
| dev Core | `ansible-relay-dev-00114-xuz` | [bb6c024a](https://console.cloud.google.com/cloud-build/builds/bb6c024a-fee7-4e51-a3f1-7ef569a6d1bc?project=943588706060) |
| dev 前端 | `ansible-web-00054-kud` | [229c14e2](https://console.cloud.google.com/cloud-build/builds/229c14e2-190f-4001-b340-ad14dbffea44?project=943588706060) |
| prod Core | `ansible-relay-prod-00065-ner` | [26f173cd](https://console.cloud.google.com/cloud-build/builds/26f173cd-80b1-490f-8341-73948ce2b2cd?project=943588706060) |
| prod 前端 | `ansible-web-prod-00050-niq` | [147f8c48](https://console.cloud.google.com/cloud-build/builds/147f8c48-0f20-4535-a730-45c188f1bf47?project=943588706060) |

## 驗證與復原資訊

- 清理前 Cloud SQL 備份：`1796827961258`，狀態 SUCCESSFUL。
- Phoenix 本機完整測試 544 項通過；前端全套測試通過。上述 Cloud Build 測試與部署均成功。
- dev／prod Core `/health`、`/readyz`、公開 API 與前端回應均正常。
- migration `20261209000008` 首次在 dev 遇到舊版 Base64 payload，已補上雙格式解析及保護舊格式留言的測試；失敗執行完整回滾。
- prod 的第一輪清理被 General 板歷史檢舉擋下，亦完整回滾；確認沒有額外文章／留言後，改為保留沒有 board FK 的歷史檢舉紀錄，並加入原樣保留測試。修正期間暫時恢復已驗證的 V3 revision，未恢復 Op-only writer。
- prod 清理成功執行：`ansible-relay-prod-migrate-p2s6t`。真正的非範例內容或其他活動仍會阻止清理。
- 此資料清理的 down migration 不會重新建立範例資料；需要復原時應依備份處理。
