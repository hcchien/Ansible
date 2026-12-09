# Elix V3 部署紀錄 — 2026-12-09

GCP 專案：`elix-498805`；Cloud Run 區域：`asia-east1`；Cloud Build triggers 區域：`global`。
應用程式與部署流程版本：`294739be`；`main`、`prod` 已同步。後續提交僅補正來源標籤及本紀錄，不重建應用程式。

## 結果

開發與正式環境共 8 個服務完成部署，最後一輪的 8 個 triggers 均為 **SUCCESS**。
每個服務均由一個已就緒 revision 承接 100% 流量；部署用的暫時標籤已清除。

| 環境 | Cloud Run 服務 | 已部署 revision | 成功的 Cloud Build |
| --- | --- | --- | --- |
| dev | ansible-relay-dev | `ansible-relay-dev-00098-gel` | [8b35e244](https://console.cloud.google.com/cloud-build/builds/8b35e244-da74-4bb6-a0de-b0346edb0b95?project=943588706060) |
| dev | ansible-web | `ansible-web-00050-huk` | [02f022c0](https://console.cloud.google.com/cloud-build/builds/02f022c0-87a9-4dbc-9217-c39023dea56c?project=943588706060) |
| dev | issuer-dev | `issuer-dev-00053-qah` | [cba58559](https://console.cloud.google.com/cloud-build/builds/cba58559-6068-4e11-8684-99d1527de820?project=943588706060) |
| dev | ansible-zkpassport-verifier-dev | `ansible-zkpassport-verifier-dev-00018-bel` | [32292e38](https://console.cloud.google.com/cloud-build/builds/32292e38-ce03-42f1-b9af-703e068a617d?project=943588706060) |
| prod | ansible-relay-prod | `ansible-relay-prod-00054-nok` | [9c63c02a](https://console.cloud.google.com/cloud-build/builds/9c63c02a-cb82-4a47-9e9d-edd36027a1b1?project=943588706060) |
| prod | ansible-web-prod | `ansible-web-prod-00046-zis` | [d5625565](https://console.cloud.google.com/cloud-build/builds/d5625565-caa2-43f2-9472-92b90d226b95?project=943588706060) |
| prod | issuer-prod | `issuer-prod-00012-mek` | [57b5b4b1](https://console.cloud.google.com/cloud-build/builds/57b5b4b1-ea13-48e9-8f68-c7718f1c3ec3?project=943588706060) |
| prod | ansible-zkpassport-verifier-prod | `ansible-zkpassport-verifier-prod-00006-kuw` | [d6cb4dec](https://console.cloud.google.com/cloud-build/builds/d6cb4dec-d443-41c4-a291-6be5272ce21d?project=943588706060) |

開發環境的各元件在修正部署腳本的過程中分次建置；所有映像均包含本次 V3 應用程式修改。正式環境四個元件由同一次 `prod` push 觸發。

## 架構與設定

- Core 直接處理內容 CRUD、簽章、session 與有效資格。前端的寫入及相容讀取設定均指向 Core，不另部署 AppView。
- 既有 hosted Op 內容一次性移入 `hosted_contents`，保留原簽章；資料庫拒絕後續 hosted Op INSERT。舊表保留。
- Core／issuer 以分環境的服務憑證互相呼叫，新增 `v3-verification-events-token-dev` 與 `v3-verification-events-token-prod`。
- Core 與 issuer 暫限一個 instance，配合尚在 process memory 的 challenge／OAuth state。Verifier 維持 private IAM，允許對應 issuer 身分呼叫。
- 簽章／custody 金鑰、資料庫、APNs 及其他非本次調整的環境變數，均已與部署前設定比對一致。
- 正式 issuer trigger 已補上部署；正式 verifier trigger 已改為正式服務；開發 issuer 不再使用另一套 inline build 設定。
- 所有 trigger 設定均已啟用且與 `scripts/gcp/triggers/` 一致。來源標籤改為記錄實際 commit 與 build ID。

## 驗證

- Phoenix：Cloud Build 上 **541 tests, 0 failures**。
- Go issuer、前端與 verifier：各自 Cloud Build 測試成功。
- 部署設定測試：5 項通過。
- 每個環境 8 項部署後檢查通過：Core health、DB ready、公開讀取、匿名 CRUD 401、匿名資格回報 401、issuer DID 文件、前端頁面、private verifier 403。
- 兩個環境的認證資格失效回報均成功（使用不存在的 probe account，未修改使用者資格）。
- 兩個 issuer 均拒絕未授權服務呼叫；有效服務憑證下，未配置的 Google OAuth 正確回傳 `oauth_provider_unconfigured`。
- 7 個公開網域路徑正常；兩個 verifier 自訂網域均維持 403。Cloud Run 的 9 個現行自訂網域對應皆為 Ready。

## 資料搬移與備份

Cloud SQL instance：`elix-498805:asia-east1:elix-dev`。dev／prod 使用不同 database secret；未因 instance 名稱而搬動正式資料庫。

- 切換前備份：`1796825896272`，狀態 **SUCCESSFUL**。
- 開發環境首次搬移：`ansible-relay-dev-migrate-r9smf`；最終 pipeline 再次執行：`ansible-relay-dev-migrate-mch7t`。
- 正式環境搬移：`ansible-relay-prod-migrate-6622h`，成功執行至 migration `20261209000007`。
- Core 切換時先啟動維護 revision，搬移成功後才切到正常 revision。搬移後應修正前進，避免直接恢復只會寫 Op 的舊版服務。

## 保留待設定事項

依本次決定，Google／GitHub OAuth 與 Turnstile 尚未建立，維持未配置狀態。`MOCK_MODE=false`、`CLIENT_INTEGRITY_ENABLED=true`，未開啟開發 bypass。部署完成不代表這些驗證功能已可使用。

現行開發入口為 `https://dev.elix.cool/`；`forum-dev.elix.cool` 沒有 DNS 記錄（NXDOMAIN）及 Cloud Run domain mapping，本次未新增此舊別名。

原工作目錄的 `.git` 受環境唯讀限制；提交與推送由隔離 checkout 完成。原目錄的程式檔與已推送版本一致，但本機 Git HEAD／index 尚未同步，仍會顯示未提交變更。
