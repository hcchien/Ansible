# Elix P1 內測紀錄

2026-12-15 · 只使用本機合成帳號與資料。兩項功能各自預設關閉。這份紀錄不授權收集真人資料。

## 內測設定

先在隔離的 Phoenix 測試資料庫執行 `MIX_ENV=test mix ecto.migrate`。新增 `consensus_topics`、`consensus_responses`、`consensus_snapshots` 及 `taste_reviews`。既有 v1 審議、V3 文章不搬移。設定值只使用第一方公開板的 `hosted_board_id`，多個用逗號分隔。

- 審議使用 `CONSENSUS_BOARDS`、獨立且穩定的 `CONSENSUS_INDEX_KEY`（至少 32 隨機位元組）、`CONSENSUS_SOCKET`。索引鍵不可在進行中任意更換。`CONSENSUS_WEB_ORIGIN` 指定 Web cookie 同源檢查，`CONSENSUS_PUBLIC_ORIGIN` 指定公開 HTTPS 分享來源，預設皆為 https://elix.cool。
- 統計程序使用 Node 26，在倉庫根目錄執行 `node tools/consensus_p1/service.mjs`。僅傳入私有 Unix socket 路徑 `CONSENSUS_SOCKET` 及獨立持久目錄 `CONSENSUS_KEYS`，勿提供資料庫或索引鍵。目錄權限 0700，每題以 Web Crypto 產生 X25519 金鑰及獨立隨機 256 位元歷史彙總金鑰，檔案 0600。socket 僅允許可信 Relay 存取。本機測試同一 OS 使用者，無法證明部署環境的權限隔離。撤下看板後仍須保留時鐘、socket 及統計服務直到最後一題到期。服務離線時拒收新票，已投者仍可撤回，銷毀工作待復線重試。
- 品味配對單獨設定 `TASTE_BOARDS` 及 `TASTE_WEB_ORIGIN`（預設 https://elix.cool）。開啟該板的 V3 公開主文，選「找口味相近的人」。不需要審議開關、索引鍵或分析程序。只啟用合成目錄。
- 新版兩端採繁體中文。登入寫入為 V3 hosted_custody，未為 self_custody 新增寫入或自動轉換。Web 使用同源代理，App 使用 V3 bearer。公開讀取免登入。

## 驗收證據

[Relay 測試](../../ansible_relay/phoenix/test/consensus_test.exs) · [Web 實際操作](e2e.mjs) · [Dart 跨端讀回](../../ansible_node/app/tool/consensus_p1.dart) · [Flutter 畫面測試](../../ansible_node/app/test/consensus_test.dart)

<a id="p1-7"></a>
### 07　生命週期

[議題交易](../../ansible_relay/phoenix/lib/ansible_relay/consensus.ex)鎖定議題列，綁定看板與期限。測試原子建立、來源、跨板拒絕、重送、簽章墓碑、凍結、結案及歸檔。舊入口只導向公開新版。

<a id="p1-8"></a>
### 08　加密與資格

單一現行密文綁定議題、陳述、參與鍵、版本與 key_id。撤回清空密文與資格，版本阻擋舊寫入。讀取前綁定臨時接收公鑰與一次性 nonce，要求同帳號在挑戰後新建的 session，120 秒內完成。合成 WebAuthn 註冊及登入走 V3 verify 端點，測試環境停用外部裝置完整性服務。驗證舊 session、替換接收公鑰及重放失敗。另用 Chrome cookie 與 Dart bearer 測試三句盲答、讀回和改票。資格以當前帳號資料於讀取、發布前後對帳，升級須重新確認，停權不可續投。模擬截止後 91 天，在停板狀態確認回應列歸零及金鑰檔消失。

<a id="p1-9"></a>
### 09　公開版與差分

[統計程序](service.mjs)只接收議題內代碼、有效性、級別及密文。每 15 分鐘產生雙樣本。跨版只保存 AES-GCM 加密的各組計數、樣本差額和邊際合計，不保存前版個人答案。任一可比較非零變動小於 G 會抑制。120 位合成 Lv.2 分兩邊各 60，初版各 45 人同意。單人改答後保留原時間和原值，註明 pending_changes。再撤回一票立即失效，重算後隱藏。核對列表、詳情、報告與彙總匯出。

<a id="p1-10"></a>
### 10　限流與派題

同帳號兩 session 並行搶最後一個名額，僅一筆 201，另一筆 429。重送、撤回不耗額度。驗證同文導回、作者輪替、已答與跳過不再派送。每輪先取有效回答數最低項，再依議題內穩定雜湊挑選。

<a id="p1-11"></a>
### 11　複核

[模擬時鐘](../../ansible_relay/phoenix/lib/ansible_relay/consensus/clock.ex)只計首次參與時間。測試冷啟動、滾動基準、提前解除、24 小時解除與兩次安靜期。處置公開理由，異人處理申訴。

<a id="p1-12"></a>
### 12　讀者頁

[Web SSR](../../ansible_distribution_frontend/src/consensus_view.mjs)及 [Flutter](../../ansible_node/app/lib/screens/consensus_screen.dart)支援看板、討論串、分享與雙樣本切換。Chrome 390px 驗證訪客 SSR 與無個人鍵，Flutter 驗證不足不自動切換。

<a id="p1-13"></a>
### 13　參與與回訪

跨端答案版號從 1、1、1 變為 1、1、2。測試同意告知、略過立場、盲答、補充陳述、重複提示、失敗重送。本人匯出於客戶端解密，回訪比較只保存公開時間。

<a id="p1-14"></a>
### 14　主持與板務

Chrome 操作鎖定、解除、建立預覽。Chrome 和 Flutter 模擬 403 驗證保留輸入。另由 Relay 測試未授權拒絕、異人申訴、復原和稽核。

## Taste Graph

<a id="tg01"></a>
### TG01　目錄與案例

[試辦目錄](../../ansible_relay/phoenix/priv/taste.json)及[共用輸入和預期輸出](../taste/cases.json)有兩領域各 11 項。22 組測試涵蓋 Alice 美食 6/8、電影 1/6，Bob 電影 5/6，分店、翻拍、排除目標後不足五項、合作、撤銷及複核。

<a id="tg02"></a>
### TG02　V3 契約與資料流

[執行時欄位與授權檢查](../../ansible_relay/phoenix/lib/ansible_relay/taste.ex)採封閉欄位表，基底為 `/api/v3/boards/:board_id/taste`。所有結果 private, no-store。

| 操作 | 請求與結果 |
|---|---|
| GET catalog 或 candidates | 僅接受 domain=food 或 film。回傳 catalog_version=1、complete、items、reviews。一次同版讀完，最多 500 篇，超過回 503 incomplete，拒絕 cursor 或額外欄位。 |
| GET reviews/:post_id | 回傳公開作者、文章 revision、附件 version、已授權聲明與稽核。文章改版時自動失效。 |
| PUT reviews/:post_id | intent_id 為 UUID，revision、version 為整數。附 domain、item_id、experienced 布林、sentiment 為 like 或 dislike、disclosure 為 self / independent / gift / paid / related / unknown、confirmed_aspects 為該領域面向至 like 或 dislike 的映射、matching_opt_in 必須 true。 |
| DELETE reviews/:post_id | 只收 intent_id、revision、version，移除聲明並保留文章。 |
| POST moderation/:post_id | 同上三欄加 action 與 reason。支援 report、hold、appeal、release，理由限 disclosure、duplicate、experience、correction。 |

跨板 404、作者或板規不足 403、舊版 409、敏感領域和未列欄位 422。讀者偏好、理由、關注及排序只在本機記憶體。Web 重新載入、Flutter 離開畫面或切換帳號後清除。連線中斷或無法取得完整版本暫停配對。匯出需本人操作，匯出檔由本人管理。

<a id="tg03"></a>
### TG03　端上比較

[JS](../../ansible_distribution_frontend/src/taste.mjs)與 [Dart](../../ansible_node/app/lib/services/taste.dart)各跑同 22 組，含反序與封鎖檢查。排除目標同系列後每系列最多一項，依 PRD `10.2 計算。只顯示雙方確認的共同面向，不啟用 AI。

<a id="tg04"></a>
### TG04　作者授權

附件隨 V3 主文 publication_id 簽署，作者可更改或撤銷，舊值不復活。測試一般發文沒有自動授權、跨板拒絕、簽章、冪等重送、舊版、利益異動、暫停、異人申訴及撤銷。複核最多 24 小時，原文仍可閱讀。

<a id="tg05"></a>
### TG05　讀者操作

[Web](../../ansible_distribution_frontend/src/taste_panel.mjs)與 [App](../../ansible_node/app/lib/screens/taste_screen.dart)提供手動補選、修正、最新、熱門、相近、探索、分域關注與清除。[Chrome 測試](../taste/browser.mjs)用合成回應驗證 6/8、只關注美食、換帳號清除及網路只送 GET 和領域。[Flutter 測試](../../ansible_node/app/test/taste_test.dart)驗證訪客自願啟用、樣本不足及讀取請求。

## 重跑

從倉庫根目錄執行。使用隔離的測試庫並設定 POSTGRES_PORT。NODE_PATH 指向含 ajv 8、ajv-formats 3、playwright-core 的 node_modules。需要 Chrome、Node 26、Dart 和已下載依賴的 Flutter。測試自行建立暫存統計程序與金鑰。

```bash
node tools/consensus_p0/validate.mjs
P0_CHROME=1 node --test tools/consensus_p0/*.test.mjs
node --test tools/taste/taste.test.mjs
node tools/taste/browser.mjs
(cd ansible_distribution_frontend && npm test)
(cd ansible_relay/phoenix && MIX_ENV=test mix ecto.migrate && CONSENSUS_CHROME=1 mix test test/{consensus,v3_direct_content,v3_hosted_custody,v3_passkey_auth,v3_qualification_lifecycle,forum_host_deliberations}_test.exs)
(cd ansible_node/app && flutter test --no-pub test/{consensus,taste,deliberations_screen_style}_test.dart test/v3_*test.dart)
```

實測 Relay 36、Flutter 114、P0 20、Web 配對 22 項通過，Web 全套 npm test 成功，21 份審議 schema 通過驗證，異動 Dart 檔靜態分析無問題。

## Constitution Review

依[工程憲章](../../docs/superpowers/specs/2026-05-24-tris-aura-engineering-constitution-design.md)與[現況檢視](../../docs/superpowers/specs/2026-05-24-engineering-constitution-compliance-review.md)，兩條線共用 V3 既有公開板與登入檢查，資料及排序隔離，不新增身分聲明、去重碼、外部主機或背景偏好收集。內測證據不代表通過正式合規驗收。

真人試辦仍受 15–17 與 TG06 阻擋。須驗證實機 Passkey、完整性服務、讀屏、部署權限隔離、KMS 輪替與備份銷毀、日誌與快取、資格事件漏送、壓測與回退。現行每題使用一把鍵，P0 的輪替原型未接到正式 KMS。跨版本計數保護屬保守規則，尚未完成獨立隱私審查。

### 高信任性意見（統計方法 1.1）

全體意見一帳號一份。高信任性意見取「作答及統計時均有效的 Lv.2」，或「本輪
明確同意且作答及統計時均有效的社群見證」的聯集。兩者重疊不重複、不加權，
不新增公開見證切片。既有答案不回填見證資格；要納入需重新作答並同意。
`verified_human` 為既有 API 識別字，方法 1.0 的歷史快照仍是 Lv.2 樣本。

部署前先套用 Relay 的見證回應遷移，部署同版統計程序與 Issuer，並以隔離的
合成議題驗證同意、撤回、到期與服務失聯。只有非護照試辦模式且已通過驗收的
Trusted Chain Issuer 才能開啟。以機密管理設定獨立 32 位元組十六進位
`ELIX_CV_CONSENSUS_KEY` 給 Relay／Issuer；Relay 的
`ELIX_CV_CONSENSUS_ISSUER` 設可信 HTTPS Issuer 來源。未設定不顯示見證同意。
只將該項已同意所需的 DID 送交 Issuer；該通道不得有內容日誌，不能給統計程序
機密或 DID。曾納入見證的未到保留期限報告不使用只監看帳號級別的快取；
見證查核中斷時暫停這類報告，而不是沿用舊的肯定資格。
