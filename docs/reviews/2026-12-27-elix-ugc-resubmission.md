# Elix 1.0.17 再送審準備

依 [12 月 12 日處理紀錄](../deployment/ugc_safety_20261212.md)，退件版本為 2026121202，案件 de96b45e-26a6-4956-834f-716967735723。已在 [Apple 審查案件](https://appstoreconnect.apple.com/apps/6792972380/distribution/reviewsubmissions/details/de96b45e-26a6-4956-834f-716967735723) 核對唯一訊息，狀態為問題未解決。版本頁及備註仍指向 2026121202。[TestFlight](https://appstoreconnect.apple.com/apps/6792972380/testflight/ios) 顯示 2026122601 準備提交。不要沿用舊文件的候選版號或舊影片。2026122601 上傳時尚未加入本次客服入口。

## Apple 實際要求

12 月 12 日審查裝置為 iPad Air 11 吋 M3 和 iPhone 17 Pro Max。唯一退件條款是 1.2。Apple 要求在登入或註冊前取得零容忍條款同意、可標記不當內容、可封鎖濫用者。封鎖必須同時通知開發者並立即移除動態中的相關內容。實機錄影需隨原案件回覆提供，並且列入 App Review Information 的 Notes，供後續送審使用。

## 已驗證

- 正式設定下 Flutter 安全、首頁、主介面與帳號測試共 40 項通過。此次修改的三個 Dart 檔靜態分析無錯誤。
- 隔離 PostgreSQL 驗證 V3 與既有安全檢舉、限流、看板審核共 36 項通過。沒有在正式站檢舉任何人。
- 正式版設定指向的 [條款](https://elix.cool/terms)、[支援](https://elix.cool/support)、[隱私權政策](https://elix.cool/privacy) 回傳 200。支援頁列出 support@reviz.tw。隱私頁仍有舊版私鑰描述，必須另行修正。
- 本機 12 月 9 日的 96 秒影片含舊版介面，不能用來證明本次修改。

## 新版實機錄影腳本

使用要提交的 TestFlight 組建、專用測試帳號及另一位同意示範的作者。先確認「探索」能找到該作者的兩篇測試貼文和一則回覆。開啟勿擾，避免拍到個人通知、驗證碼、真實姓名或護照。保留原始畫面，勿用模擬器或測試截圖冒充實機。

1. 在已登出狀態，點「我 → 安全與封鎖」，短暫展示聯絡方式。返回點「登入」。停在零容忍條款、未勾選的核取方塊及停用的繼續按鈕，勾選後再繼續登入。
2. 進入「探索」找到測試作者。先完整顯示兩篇貼文，再從回覆的「⋯ → 檢舉內容」選擇其他，註明 App Review demonstration，提交並等候送達提示。若顯示待送，先重試。確認管理端能查到對應事件。
3. 回到測試貼文，選「⋯ → 封鎖並檢舉使用者」，確認後展示作者的兩篇貼文立即消失。重新整理後確認仍隱藏。
4. 到「我 → 帳號與設定 → 安全與封鎖」，展示封鎖清單、待送數及解除封鎖入口。錄完後由授權人員按正常流程結案，勿處分測試作者。

## Review Notes 英文草稿

Elix allows public reading without an account. Select Sign in to see the zero-tolerance terms before account creation or authentication. Continue is disabled until you check the agreement box.

After signing in, open Explore. On another author's post or reply, tap the three-dot menu and select Report content or Block and report user. No passport or additional verification is required for either action. Blocking immediately hides that author's content for this account on this device. If delivery fails, the report remains queued for retry.

To review blocked users or retry reports, open Me → Account & settings → Safety and blocked users. Signed-out users can open Me → Safety and blocked users for support, terms and privacy information. Our support address is support@reviz.tw.

## 送出前

- 在 Apple 後台逐條核對最新回覆、可用組建、審查登入方式與審查員可重現的測試內容。勿提供私人 Passkey。
- 依 [Apple 1.2](https://developer.apple.com/app-store/review/guidelines/#user-generated-content) 確認發布前過濾、處理時效、檢舉與封鎖及公開聯絡資訊。核實通知到達營運端，只有後端測試或寫入紀錄不足以證明郵件已送達。
- 影片經查核後，於審查對話提供實機影片並在 Review Notes 加入相同且可由審查員開啟的連結。填入實際版號和操作時間點，確認無個資再送出。
- 另查核 V3 帳號刪除流程及隱私揭露，這些是上架風險，尚未確認為本案退件原因。
