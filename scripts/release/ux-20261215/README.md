# Elix 2026-12-15 介面更新

Web 以 ansible-web-prod-00123-pit 的映像摘要為基底，只複製 Dockerfile.web 指定的伺服器與介面檔案。Cloud Build 4730b4b0-855b-44c0-aebf-8cf8c01de071 成功。先部署零流量候選，再切換至 ansible-web-prod-00125-cil。實際流量見 [traffic.json](traffic.json)。如遇回歸，回切至 ansible-web-prod-00123-pit。

[候選](candidate-smoke.json)及[正式站](production-smoke.json)各通過 15 項檢查，包含首頁、登入畫面、公開留言 API、政策頁、靜態檔案雜湊比對及試辦開關。兩版本直接請求 /healthz 都收到 Google 404，健康狀態另由 Cloud Run Ready、首頁與 API 驗證。切流後初次查詢未發現新版本的 HTTP 5xx。

iOS 沿用 12 月 14 日的 production.json 發行流程。1.0.17（2026121501）發行靜態分析及 161 項測試通過，已驗證正式簽章、Bundle ID、APNs 和 production.json 設定。[全量測試的已知失敗與 UI 審查](../../../docs/reviews/2026-12-15-elix-ui-ux.md)另列。

## Constitution Review

本次只更新 Web 和 iOS 用戶端。正式 Relay 的 V3 審議目錄及抽查的品味路徑回傳 404，試辦真人資料驗收尚未完成。Web 映像設定 ELIX_DISCUSSION_PILOTS=false，App 正式環境不顯示 V3 審議與品味入口。社群見證預覽維持關閉。未變更 Relay、Issuer、資料庫、身分與授權規則。

## TestFlight

2026-12-15 20:51:58（台北）Xcode 回報 Upload succeeded，Apple 已開始處理。未確認測試群組可下載。詳見 [上傳紀錄](../../../deliverables/ios/1.0.17-2026121501/upload.log)。
