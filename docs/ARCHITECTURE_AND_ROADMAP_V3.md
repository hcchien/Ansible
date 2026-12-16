# Ansible / Elix V3 — Architecture & Product Roadmap

> **版本定位：** Pragmatic Low-Friction Architecture（務實低摩擦架構重構版）  
> **狀態：** Active Single Source of Truth（2026-12-09 啟用，對應 [工程憲章 V2.0](superpowers/specs/2026-05-24-tris-aura-engineering-constitution-design.md)）  
> **核心目標：** 解決當代社群網路充斥 AI 機器人、免洗帳號與帶風向網軍的痛點，打造「零門檻閱讀、無感防腳本、按需驗證真人」的高信任中文討論區，同時保留底層帳號與內容的可攜性（Credible Exit）。

---

## Constitution Review

依 [AGENTS.md](../AGENTS.md) 與 [Tris-Aura / Elix 工程憲章 V2.0](superpowers/specs/2026-05-24-tris-aura-engineering-constitution-design.md)（2026-12-09 修憲版）審查，本架構與路線圖已全數納入憲章 V2.0 授權範圍（詳見 [Compliance Review 2026-12-09 附錄](superpowers/specs/2026-05-24-engineering-constitution-compliance-review.md#2026-12-09-addendum-constitution-v20--v3-transition)）：

1. **身分託管與強度揭露（Base Rule 1）**：預設採用憲章 V2.0 授權的 `hosted_custody`（後端代簽 `did:elix`），UI 明確揭露託管狀態且不宣稱 `self_custody`；不得靜默降級既有 V2 自管金鑰帳號；保留 `did:elix` 與可驗證的當前文章簽章；V3 直接 CRUD 不產生 Op，匯出與控制權移交列為 Later。
2. **離機資料與私密內容邊界（Base Rule 2）**：Thin Client 僅適用於公開討論區；既有私密筆記、私密看板與 1:1 加密聊天室維持凍結／fail-closed，不得將既有本地私密資料未加密遷移至伺服器；跨裝置「草稿暫存 → 手機掃碼驗證補發」須明確告知使用者並採短時效 TTL 自動銷毀。
3. **最小揭露需求（Base Rule 3）**：前端與看板僅取得最小決策依據（`trust_tier` `0`/`1`/`2` 與 `custody_class`），不暴露任何真實身分、門號或證件資訊。
4. **原始個資隔離（Base Rule 3）**：原始手機門號、護照號碼、身分證字號、MRZ、晶片資料、生物特徵與私鑰絕不進入持久化資料庫、Relay Op、AppView 讀取模型、Log 或聯邦負載；所有驗證僅限於獨立 Verification / Issuer 服務邊界內執行（護照 NFC 優先沿用本地 ZKPassport 證明，後端核驗路徑嚴守記憶體即焚）。
5. **可解釋防刷與治理（Base Rules 4, 6, 7）**：`ClientIntegrityVerifier`（App Attest / Play Integrity / reCAPTCHA Enterprise）攔截、限流與版主處置皆具備明確 `reason_code`；非硬體驗證環境（如 Web）降級至明確標示的低信任路徑而非靜默封鎖；看板提供透明排序切換與公開版主操作日誌（Audit Log）。
6. **去重 Nullifier 衛生（Base Rules 3, 5）**：`verified_nullifiers` 僅存於獨立 Verification / Issuer 邊界，採用帶域分離前綴之金鑰雜湊 `HMAC-SHA256(Server_Pepper, "elix:nullifier:v1:<source>:" || Normalized_Unique_ID)`，且明確區分 `Lv.1`（帳號／門號去重）與 `Lv.2`（證件唯一真人，含 90 天轉移冷卻期；轉移時撤銷舊帳號該來源資格，其他有效資格保留）。
7. **低門檻閱讀與可退出性（Base Rules 1, 5, 6）**：公開內容零登入即可閱讀（Web First SSR）；保留 `Lv.0` 低門檻互動路徑、文章與資料匯出，以及 PMF 後解鎖 `did:elix` 自管金鑰與節點遷移的 Credible Exit。
8. **外部節點合規標示（Scope & Compliance）**：冷啟動期採單一官方廣場模式隱藏多節點與聯邦入口；未來於 Later 階段重啟外部節點或聯邦時，須恢復顯示外部節點之 `constitution_compliance` 等級。

---

## Part 1: 核心架構重構設計（Architecture Redesign）

### 1. 架構範式轉移（Paradigm Shift）

為了打破冷啟動期「使用門檻過高、轉換率低、端側同步與簽章易出錯」的僵局，V3 架構將「表層產品體驗」與「底層協議主權」徹底解耦：

| 架構維度 | V2 舊設計（高摩擦防禦型） | V3 新設計（低摩擦成長型） | 解決的痛點 |
|---|---|---|---|
| **客戶端狀態** | Local-first 重度端側資料庫（Drift/SQLite）+ Delta Sync | **Thin Client**（無業務資料 Local Storage），全面直連 AppView API | 消除同步衝突、初次載入慢、跨裝置狀態分裂與端側簽章報錯。 |
| **入口與載體** | App 為主，強制建立錢包與金鑰保管 | **Web First（SSR 秒開可讀）** + 輕量原生 App，10 秒 Passkey / 社群登入 | 外部連結點開即看，零下載門檻，大幅提升分享轉換率。 |
| **身分與簽章** | 端側私鑰即時簽署每筆 Op，預設自管金鑰 | **`hosted_custody`（後端代簽）+ Session Cookie**，`did:elix` 退居底層 | 換機或跨 Web/App 登入狀態無縫同步；保留未來「匯出金鑰」的逃生艙。 |
| **反自動化機制** | 依賴重型硬體金鑰託管或軟體裝置指紋 | **App Attest (iOS) / Play Integrity (Android) / reCAPTCHA Enterprise (Web)** | 0 秒使用者摩擦，從作業系統硬體層直接封殺模擬器與腳本農場。 |
| **真人驗證 (Sybil Resistance)** | 自建數位皮夾（VC Wallet），註冊即面臨高門檻 | **漸進式信任階梯 + 獨立驗證服務單向 Nullifier 去重**（不存個資、無皮夾心智） | 隨手收簡訊即可參與多數討論；高敏感看板按需觸發護照 NFC / TW FidO。 |

### 2. 系統拓撲與資料流（System Topology — Modular Monolith）

依 2026-12-09「跳過 Op」決策，公開討論區的 V3 寫入採直接 CRUD。Elix Core API 在同一資料庫交易內檢查 Session 對應帳號、當下資格與作者權限，簽署當前內容版本，直接新增／更新 `hosted_contents`；讀取 API 查同一張權威資料表，不經 `ops` 或 Projector。

| 元件 | V3 職責 |
|---|---|
| Web／Native Thin Client | `POST /api/v3/content` 發布，`PATCH`／`DELETE /api/v3/content/:entity_type/:entity_id` 編輯／刪除；不組裝 Op，也不逐篇出示 VC。 |
| Elix Core API | 資格及看板授權、原作者檢查、版本衝突檢查、`hosted_custody` Ed25519 代簽；草稿接力與種子內容共用直接儲存流程。 |
| PostgreSQL | `hosted_contents` 保存每篇當前內容、版本及簽章；編輯原地更新，刪除清除正文並留下簽署的刪除標記。追蹤關係在同一交易直接更新。 |
| Verification／Issuer | 繼續獨立保存 Nullifier、驗證結果與生命週期；一般發文不呼叫手機 verifier。 |

`elix.publication.v1` 簽署文件涵蓋作者 DID、內容型別／ID、publication ID、版本、正文、刪除狀態、建立／發布時間及金鑰版本；公開 API 回傳簽章與簽署文件。這是當前版本的來源驗證，不是 append-only 歷史或可重播同步紀錄。

舊 `/api/v3/ops` 僅保留為相容轉接，內部同樣直接 CRUD；舊回應中的 `op_id`／`log_id` 是 publication ID／排序序號別名，不代表存在 Op。V2 的 Op、Delta 與舊投影模組保留供既有 V2 路徑，V3 不再呼叫它們。Migration `20261209000007` 將既有 hosted 帳號最後接受的 Op 狀態轉為當前內容，保留原簽章格式 `elix.op.v1`，不重新偽造簽章。

**切換部署**：先暫停舊 V3 writer，執行 migration，再啟動新版 Core 與客戶端；不要讓舊版持續只寫 `ops` 而新版只讀內容表。匯出、歷史重播、聯邦及帳號移轉不屬於本輪直接 CRUD 實作。

### 3. 三層縱深防禦與信任階梯（Trust & Anti-Sybil Ladder）

將防網軍機制拆解為「無感硬體閘門」與「兩級一人一號 Nullifier」，徹底摒棄不可靠的純軟體裝置指紋：

#### P0：全域無感硬體閘門（Client Integrity Gate）

* **機制**：抽象化為統一的 `ClientIntegrityVerifier` 介面：
  * **iOS App**：Apple App Attest（驗證正版 App 與未越獄實體硬體）。
  * **Android App**：Google Play Integrity API（門檻設為 `MEETS_DEVICE_INTEGRITY` 兼顧相容性）。
  * **Web 端**：Google Cloud reCAPTCHA Enterprise（無感人機驗證）。
* **觸發時機**：僅在「註冊 / 登入換取 Session」及「敏感操作（綁定門號、證件驗證、開立看板）」時執行，日常發文與互動憑已驗證的 Session 放行，確保零延遲。
* **合規要求**：所有拒絕或降級皆附明確 `reason_code`；非硬體驗證環境（如 Web 或未內建 Play Services 的裝置）提供可預期且明確標示的低信任路徑，不靜默封鎖。

#### 帳號信任等級（Account Trust Tiers）

全站不持久化儲存任何真實姓名、身分證號、護照號碼或手機門號明文，僅在獨立驗證服務（Verification / Issuer Boundary）中提取穩定唯一識別值（或驗證本地 ZKPassport 證明輸出之 scoped commitment），計算帶域分離前綴之單向雜湊並存入獨立的 `verified_nullifiers` 表：

$$\text{Nullifier} = \text{HMAC-SHA256}(\text{Server\_Pepper},\; \text{"elix:nullifier:v1:"} \parallel \text{Source} \parallel \text{":"} \parallel \text{Normalized\_Unique\_ID})$$

* **Lv.0：基本帳號（系統 Passkey：FaceID / TouchID + 原生 WebAuthn 跨裝置 QR Code，10 秒開通）**
  * **權限**：全站可讀、按讚、追蹤，可在「完全開放看板（`min_post_tier = 0`）」留言。
  * **限制**：無法在防腳本或真人看板發言；討論串預設提供「一鍵只看真人留言」過濾器。
* **Lv.1：防腳本認證帳號（Google / GitHub OAuth Nullifier，\$0 成本、10 秒完成；SMS OTP 保留為選配）**
  * **機制**：使用者透過 Google / GitHub OAuth 完成帳號連結，獨立驗證服務驗證 OAuth subject（GitHub 可加檢帳號建立天數與已驗證信箱），以域分離雜湊強制「一 OAuth 帳號對一 Elix 帳號」；驗證後即焚、不持久化 Email 明文。
  * **權限**：解鎖全站 80% 的「一般討論版（`min_post_tier = 1`）」發言權。明確標示為防腳本認證層級，與證件級唯一真人（`Lv.2`）區隔。
* **Lv.2：強驗證真人 + 屬性資格（晶片護照 NFC / ZKPassport + 無感底層自建皮夾，60 秒按需觸發）**
  * **機制**：手機 NFC 感應晶片護照，本地產生 ZKPassport 證明（原始晶片資料不離機），獨立驗證服務透過 `ansible-zkpassport-verifier` 核驗後：
    1. 寫入證件域分離雜湊至隔離 `verified_nullifiers`（強制一證一號 + **90 天冷卻期**帳號轉移，舊帳號失去該來源資格；無其他有效資格時降至 `Lv.0`）；
    2. 萃取最小布林資格旗標 `verified_attributes`（如 `twn_citizen`、`age_18_plus`）同步至帳號供看板權限判斷；
    3. 同步簽發最小揭露 W3C VC **靜默存入 App 底層加密皮夾（Silent Wallet）**（退居帳號進階設定檢視／匯出，表層體驗完全無感）。
  * **權限**：解鎖「高敏感專區（政治、財經、國籍／年齡限定看板，`min_post_tier = 2`）」發言權、開立新看板（當版主）、發起全站投票，並獲得「Lv.2 強驗證真人」徽章。

#### 一般登入沿用有效資格（2026-12-09 產品決策）

本節為已確認的產品規則。2026-12-09 已完成 Core 資格生命週期及 issuer 失效通知實作與本機測試；部署仍須套用 migration 及設定服務間通知。

* **登入與資格分離**：使用者透過已綁定同一帳號的 Passkey／OAuth 等既有登入方式取得 Session，沿用 server 保存且仍有效的驗證等級與必要資格。不得僅因登入成功就提高驗證等級。
* **Session 到期不代表資格到期**：登出、Session 到期或一般重新登入，不清除仍有效的資格，也不要求手機重新出示 VC／VP 或重新執行 NFC 驗證；重新登入本身不得延長資格效期或恢復已撤銷資格。
* **寫入時授權**：每次發文及其他受限操作，由 server 檢查有效 Session、帳號狀態、當下有效資格與目標看板權限。不得只依賴前端傳入的等級、布林屬性或登入時保存的過時資格快照。
* **資格失效**：到期、撤銷或停權使資格不可用時，拒絕需要該資格的操作，回傳明確原因並依原因提供重新驗證或復原引導。仍有效的 Session 不得繞過這項限制；單一資格失效不等於所有資格都失效。
* **手機 VC 的角色**：第三層真人驗證（現有資料值 `trust_tier = 2`，文件稱 `Lv.2`）的 Silent Wallet 保留 VC，供未來外部出示及互通使用；一般登入與日常發文不以手機 VC 出示作為必要條件，也不因這兩種操作重新執行 NFC 證明驗證。
* **簽章分離**：文章發布簽章與真人資格驗證為不同流程；本項登入決策不改變現有 `hosted_custody` 代簽方式，不引入逐篇手機簽署要求。既有 P0 登入完整性檢查仍適用。

驗收條件：有效資格在 Session 到期後重新登入仍可使用；資格在 Session 存續期間失效後，下一次受限操作即不得使用該失效資格；上述一般登入與正常發文流程均不要求手機 VC／NFC 互動。已以 Email／Passkey 登入、Session 到期、資格到期／撤銷／停權及單一屬性失效測試驗證；寫入測試涵蓋發文、編輯、回覆、投票及開板。

實作保存 `hosted_accounts.verification_grants`，按來源及屬性計算有效資格。既有資料以 `legacy` grant 保留原資格，不臆測歷史效期；無來源資料的 legacy grant 在收到來源失效通知時採保守失效處理。新護照驗證使用 issuer 簽發憑證的有效期限；未提供效期的資格不以 Session TTL 代替。Issuer 的 V3 撤銷／停權入口透過認證 callback 同步 Core，失敗回傳 `503` 供重試；直接修改 issuer DB 或其他 VC 狀態入口不會自動同步。部署設定與限制見 [Core README](../ansible_relay/phoenix/README.md#v3-account-qualification-lifecycle) 與 [issuer README](../ansible_issuer/go/README.md#environment-variables)。

### 4. 核心產品功能轉譯（Product Design Principles）

1. **漏斗倒置（Value First, Friction Later）**：
   * 外部連結點開直接閱讀全文與討論串，不擋登入牆。
   * 只有在用戶點擊受保護看板的「回覆/發文」時，才彈出對應等級的驗證引導；若用戶正在電腦前或手邊沒護照，支援「先存為短時效暫存草稿 → 掃碼手機補驗證後自動發布」（草稿於發布或 TTL 到期後自動刪除，並於介面明確告知暫存狀態）。
2. **演算法透明與可帶走的帳號（憲章 V2.0 精神落實）**：
   * 首頁明確提供「純時間序」與「真人熱度」切換，拒絕黑箱降觸及。
   * 每個看板內建公開的「版主治理日誌（Audit Log）」，刪文、鎖文與處置原因全站可查。
   * 隱藏多節點與聯邦設定，全站集中於單一官方廣場；在帳號設定中明確標示 `hosted_custody` 託管狀態，並將「匯出我的所有文章與 `did:elix` 金鑰主權移交」列為 Later 的 Credible Exit 路徑，兌現「帳號與內容永遠屬於你」的承諾。

---

## Part 2: V3 執行路線圖（Roadmap）

### Phase 1：架構大瘦身與無感閘門建置（Now — 目標：2 週內完成）

**核心目標：** 移除端側同步與本地簽章包袱，打通純 API 驅動與 P0 硬體防刷閘門。

* [x] **客戶端去 Local Storage 化（Thin Client 改造）**
  * 凍結/移除 App 端公開討論區的 Drift 本地資料庫同步與 Delta Sync 邏輯，統一改由 AppView REST API 讀取時間軸、看板與討論串（既有本地私密內容維持 fail-closed，不靜默遷移至伺服器）。
  * 移除前端預設「組裝 Op → Rust FFI 本地簽署」路徑，改為標準 JSON API 請求，由 Relay 驗證 Session 後在後端代簽（Server-signed `did:elix`，標註 `hosted_custody`；既有 V2 自管帳號不靜默降級）。
  * 移除手機端 VC 數位皮夾檔案儲存與解析介面，改為直接讀取帳號狀態 `trust_tier`（`0` / `1` / `2`）與 `custody_class`。
* [x] **建置 P0 無感硬體驗證閘門（`ClientIntegrityVerifier`）**
  * **iOS**：整合 Apple App Attest（Key generation + Attestation 驗證），綁定至登入/註冊 Session 簽發與敏感操作流程。
  * **Android**：整合 Google Play Integrity API（驗證 `MEETS_DEVICE_INTEGRITY` 與 App 簽章雜湊）。
  * **Web**：在註冊與登入表單接入 Google Cloud reCAPTCHA Enterprise。
  * 統一回傳可觀測之 `reason_code` 並保留 Web / 低信任降級路徑。
* [x] **清理舊版 UI 複雜度**
  * 隱藏多 Relay / Host 選擇器、1:1 加密聊天室（Messenger）、ActivityPub / Nostr 聯邦設定與本機復原／皮夾欄位，集中所有早期流量於單一官方廣場（預設啟用 `ANSIBLE_V3_THIN_CLIENT=true`）。
  * 修復中文介面殘留英文與協議術語的 i18n 問題（V3 發文與開版表單、舊版開版／發文表單與 Web 繁中介面）。

### Phase 2：信任階梯與低摩擦驗證漏斗（Next — 目標：第 3～4 週）

**核心目標：** 上線 Lv.1 手機門號去重與 Lv.2 按需護照驗證，讓「真人討論區」的差異化價值真正可用。

* [x] **後端 Nullifier 去重引擎與隔離資料庫改造**
  * 在獨立 Verification / Issuer 邊界建立 `verified_nullifiers` 資料表（`nullifier_hash`, `source`, `tier`, `account_id`, `bound_at`, `cooldown_until`, `status`），實作記憶體即焚與域分離 `HMAC-SHA256` 雜湊邏輯。
  * 實作「同證件轉移帳號 + 90 天冷卻期」狀態機，轉移時撤銷舊帳號該來源資格，依其餘有效資格重算等級，並明訂撤銷／停權行為。跨服務轉移失敗的補償機制須另行驗證，不宣稱跨服務原子性。
* [x] **Lv.1 基礎真人驗證（SMS OTP + 號段風控）**
  * 串接簡訊 OTP 服務與電信號段查詢（阻擋 VoIP 虛擬門號與接碼平台），完成「一號一帳」綁定且不持久化明文門號。
* [x] **Lv.2 護照 NFC 驗證 UX 重構（按需觸發 + 草稿保留）**
  * 將原有的護照 NFC 驗證流程抽離皮夾心智，包裝成單次「匿名真人認證」精靈（優先沿用既有本地 ZKPassport 證明與 `ansible_zkpassport_verifier` 邊界）。
  * 實作「短時效草稿暫存（含 TTL 自動銷毀與明確揭露）+ 電腦掃 QR Code 喚起手機 NFC 感應補發」跨裝置接力體驗。
* [x] **看板防禦等級與前端過濾器上線**
  * 將 `min_post_tier` 轉化為開版時的直覺選項：「完全開放（Lv.0）」、「一般真人版（Lv.1 預設）」、「強驗證專區（Lv.2）」。
  * 討論串頂部上線「一鍵只看已驗證真人留言」切換開關，並在留言旁顯示明確區分之 Lv.1 / Lv.2 匿名真人徽章。

### Phase 3：冷啟動與公開透明治理（Launch — 目標：第 5～6 週）

**核心目標：** 開放公測，驗證訪客轉註冊與真人驗證轉化率。

* [x] **種子看板與內容暖機**
  * 建立 5～8 個高討論度主題看板（如：台灣時事、科技工程、投資理財、數位生活），由種子創作者進駐發布首波議題（`V3Seeder` + `mix elix.seed_v3`，預設冪等建立 6 個主題看板與歡迎討論串）。
  * 確保 Web 端所有文章與看板頁具備完整 SSR 與動態 OG 預覽圖（`/og/boards/:boardId.svg`、`/og/boards/:boardId/threads/:threadId.svg` 與 `<main data-ssr-preview>`），方便分享至 Threads / LINE / PTT。
* [x] **透明治理與數據觀測**
  * 在每個看板公開「版主操作日誌（Audit Log）」（含 `reason_code`，提供 `GET /api/v1/boards/:board_id/audit-log` 並於 Web 與 Flutter 看板頁顯示）。
  * 透過聚合指標（`/metrics`，不含個人識別輸出）追蹤核心健康度：Web 訪客瀏覽量、註冊數、`Lv.1` 門號驗證轉化率、`Lv.2` 護照驗證轉化率，以及已驗證真人留言留存作者數。

### V3.1：Passkey 跨裝置 QR、\$0 OAuth 防刷與靜默自管皮夾（Completed）

* [x] **憲章 V2.1 與架構規格同步**（`2026-05-24-tris-aura-engineering-constitution-design.md`、`ARCHITECTURE_AND_ROADMAP_V3.md`）
* [x] **真實 WebAuthn Passkey + 原生跨裝置 Hybrid QR Code**
  * Elix Core API：`hosted_passkey_credentials` / `hosted_webauthn_challenges` migration、`V3PasskeyAuth`（`Wax.register` / `Wax.authenticate`，刻意省略 `authenticatorAttachment` 以啟用系統原生跨裝置 QR Code，並支援多 origin 與 `sign_count` 重放防護）。
  * Web 與 Flutter：`registerV3Passkey` / `loginV3Passkey`（`navigator.credentials` 與 `NativeWebAuthnPlatform`），登入頁以 Passkey 為首選。
* [x] **\$0 成本 Lv.1 防刷：Google / GitHub OAuth + 域分離 Nullifier**
  * Verification Service：`OAuthService`（PKCE + 單次 state、不可變 `sub`/numeric `id` 雜湊去重、記憶體即焚零明文 Email、GitHub 帳號年齡門檻、未設定憑證時 fail-closed）。
  * Elix Core API、Web、Flutter：`POST /api/v3/verify/oauth/{start,complete}` 與誠實標籤（Lv.1 已驗證帳號）。
* [x] **即時接線 `ansible-zkpassport-verifier`、`verified_attributes` 與靜默皮夾（Silent Wallet）**
  * Verification Service：`HTTPPassportProofVerifier`（支援 Cloud Run IAM 身分權杖），自動衍生 `verified_attributes`（`twn_citizen`、`age_18_plus`）並透過 `IssueSilentPassportCredentials` 簽發最小揭露 W3C VC。
  * Elix Core API：於 `hosted_accounts.verified_attributes` 持久化布林屬性（降級至 Lv.0 時自動清除）、在 `V3OpsController` 執行屬性看板門檻（`posting_requires_attributes`），並將 `silent_credentials` 透傳回裝置端而不落庫。
  * Flutter：`V3SilentWalletStore` 在背景靜默儲存最小揭露 W3C VC，日常介面零干擾，僅於「帳號 → 進階（Silent Wallet）」提供檢視與退出匯出。

### Later（PMF 驗證後再行重啟的技術儲備）

以下模組已完成底層設計或部分實作，在產品達到穩定活躍用戶規模前維持凍結，隨時可作為進階功能解鎖：

1. **台灣在地官方憑證擴充**：待外部合作審批完成後，將 TW FidO / MobileMoica 接入 Lv.2 Nullifier 驗證源，讓沒有護照的台灣用戶也能用自然人憑證取得 Lv.2 資格。
2. **自主權升級（Credible Exit & Self-Custody）**：開放進階用戶匯出所有文章與 `did:elix` 私鑰／輪換控制權、切換為自管簽章模式（`self_custody`）、或遷移至自建的第三方 Relay 節點。
3. **跨協議橋接與聯邦**：重啟 `did:plc`（Bluesky Bridge）、ActivityPub 與 Nostr 互通，以及多 AppView 擴展架構與外部節點 `constitution_compliance` 標示。

---

> **治理與憲章狀態註記（Constitution V2.0 Alignment）**  
> 本架構（V3）不再以非正式覆寫備忘繞過憲章，而是依 **2026-12-09 正式修訂之 [Tris-Aura / Elix 工程憲章 V2.0](superpowers/specs/2026-05-24-tris-aura-engineering-constitution-design.md)** 運作：明確授權 `hosted_custody`（後端代管與代簽 `did:elix`）、公開討論區 Stateless Thin Client、P0 `ClientIntegrityVerifier` 與三層 Nullifier 信任階梯，同時嚴格維持零明文個資儲存、私密內容 fail-closed、公開治理透明與 Credible Exit 可退出性。

## 2026-12-16 跨端驗收補充與 Constitution Review

依 [V3 審查](reviews/2026-12-16-v3-prd-audit.md)，前述勾選記錄實作進度。Phase 2 草稿、篩選與 Phase 3 分享、排序須補驗。[補驗清單](superpowers/todos/2026-12-15-elix-consensus-and-disagreement.md#v3-補驗與交付)追蹤下列要求。

- 公開內容的簽章標示只依明確驗章結果，與作者名稱、帳號等級分開。真人優先按等級與序號分頁，資料未變時翻完各頁與一次讀取的內容及順序一致。
- 受限看板發文或回覆前，明示公開內容、代管、暫存期限和驗證後自動發布。只有本人選擇接力才暫存。QR 僅傳隨機識別與驗證等級。同帳號確認後補驗，重新查驗資格與板規，取消、到期或發布後清除，重試不得重複發布。私密內容禁止接力。
- Web 與 App 討論串可篩選 Lv.2 回覆，保留原文。公開永久連結應直接提供可讀內容與 OG，刪除、受限或不可確認時不輸出受保護資料。種子板依 12/09 清理決策維持手動建立，5–8 板為營運目標，禁止為湊數恢復示範資料。
- 沿用工程憲章 V2 的公開直接寫入、當前簽章、資格隔離與隱私邊界。單獨驗收功能部署、真人資料授權與試辦研究成效。
