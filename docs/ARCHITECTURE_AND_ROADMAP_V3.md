# Ansible / Elix V3 — Architecture & Product Roadmap

> **版本定位：** Pragmatic Low-Friction Architecture（務實低摩擦架構重構版）  
> **狀態：** Active Single Source of Truth（2026-12-09 啟用，對應 [工程憲章 V2.0](superpowers/specs/2026-05-24-tris-aura-engineering-constitution-design.md)）  
> **核心目標：** 解決當代社群網路充斥 AI 機器人、免洗帳號與帶風向網軍的痛點，打造「零門檻閱讀、無感防腳本、按需驗證真人」的高信任中文討論區，同時保留底層帳號與內容的可攜性（Credible Exit）。

---

## Constitution Review

依 [AGENTS.md](../AGENTS.md) 與 [Tris-Aura / Elix 工程憲章 V2.0](superpowers/specs/2026-05-24-tris-aura-engineering-constitution-design.md)（2026-12-09 修憲版）審查，本架構與路線圖已全數納入憲章 V2.0 授權範圍（詳見 [Compliance Review 2026-12-09 附錄](superpowers/specs/2026-05-24-engineering-constitution-compliance-review.md#2026-12-09-addendum-constitution-v20--v3-transition)）：

1. **身分託管與強度揭露（Base Rule 1）**：預設採用憲章 V2.0 授權的 `hosted_custody`（後端代簽 `did:elix`），UI 明確揭露託管狀態且不宣稱 `self_custody`；不得靜默降級既有 V2 自管金鑰帳號；完整保留 `did:elix` 與可驗證 Op 資料結構以兌現 Credible Exit。
2. **離機資料與私密內容邊界（Base Rule 2）**：Thin Client 僅適用於公開討論區；既有私密筆記、私密看板與 1:1 加密聊天室維持凍結／fail-closed，不得將既有本地私密資料未加密遷移至伺服器；跨裝置「草稿暫存 → 手機掃碼驗證補發」須明確告知使用者並採短時效 TTL 自動銷毀。
3. **最小揭露需求（Base Rule 3）**：前端與看板僅取得最小決策依據（`trust_tier` `0`/`1`/`2` 與 `custody_class`），不暴露任何真實身分、門號或證件資訊。
4. **原始個資隔離（Base Rule 3）**：原始手機門號、護照號碼、身分證字號、MRZ、晶片資料、生物特徵與私鑰絕不進入持久化資料庫、Relay Op、AppView 讀取模型、Log 或聯邦負載；所有驗證僅限於獨立 Verification / Issuer 服務邊界內執行（護照 NFC 優先沿用本地 ZKPassport 證明，後端核驗路徑嚴守記憶體即焚）。
5. **可解釋防刷與治理（Base Rules 4, 6, 7）**：`ClientIntegrityVerifier`（App Attest / Play Integrity / Turnstile）攔截、限流與版主處置皆具備明確 `reason_code`；非硬體驗證環境（如 Web）降級至明確標示的低信任路徑而非靜默封鎖；看板提供透明排序切換與公開版主操作日誌（Audit Log）。
6. **去重 Nullifier 衛生（Base Rules 3, 5）**：`verified_nullifiers` 僅存於獨立 Verification / Issuer 邊界，採用帶域分離前綴之金鑰雜湊 `HMAC-SHA256(Server_Pepper, "elix:nullifier:v1:<source>:" || Normalized_Unique_ID)`，且明確區分 `Lv.1`（電信門號去重）與 `Lv.2`（證件唯一真人，含 90 天轉移冷卻期與舊帳號自動降級至 `Lv.0`）。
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
| **反自動化機制** | 依賴重型硬體金鑰託管或軟體裝置指紋 | **App Attest (iOS) / Play Integrity (Android) / Turnstile (Web)** | 0 秒使用者摩擦，從作業系統硬體層直接封殺模擬器與腳本農場。 |
| **真人驗證 (Sybil Resistance)** | 自建數位皮夾（VC Wallet），註冊即面臨高門檻 | **漸進式信任階梯 + 獨立驗證服務單向 Nullifier 去重**（不存個資、無皮夾心智） | 隨手收簡訊即可參與多數討論；高敏感看板按需觸發護照 NFC / TW FidO。 |

### 2. 系統拓撲與資料流（System Topology — Modular Monolith）

在 V3 Thin Client 模式下，客戶端不再拉取全站 Op Delta 同步到本地 SQLite，因此將原本拆分的 **Relay + Forum Host + AppView Read Plane** 整併為單一 Elixir/Phoenix 主服務（**Elix Core API**，單一 PostgreSQL + Redis），寫入 `ops` 表後即於同進程內**同步投影至 Read Plane（0ms Read-Your-Own-Writes 延遲）**，徹底消除跨服務 HTTP Poller 與雙份資料庫維運成本；同時維持 `ops` 表與 `did:elix` 簽章格式以保留 Credible Exit，並僅將高敏感的 **Verification & Nullifier Service** 維持獨立隔離邊界：

```text
┌─────────────────────────────────────────────────────────────────────────┐
│                        Clients (Stateless / Thin)                       │
│   [ Web Browser (SSR/SPA) ]              [ iOS / Android Native App ]   │
│   • 無業務資料 Local Storage              • 無 Drift/SQLite 業務同步      │
│   • httpOnly Session Cookie              • Keychain/Keystore 存 Token    │
└────────────────────────────────────┬────────────────────────────────────┘
                                     │ 單一 API Base URL（讀寫整合）
                                     ▼
┌─────────────────────────────────────────────────────────────────────────┐
│         Elix Core API (單一 Phoenix Modular Monolith + PG + Redis)      │
│                                                                         │
│  [ Write & Auth Plane ]  ──同進程即時投影(0ms)──►  [ Read Plane ]         │
│  • ClientIntegrityVerifier                       • 時間軸 / 看板 / 搜尋   │
│    (App Attest / Play Integrity / Turnstile)     • 純時間序 / 真人熱度    │
│  • 後端代簽 Op (`did:elix`, `hosted_custody`)    • 只看真人過濾器         │
│  • 看板門檻檢查 (`min_post_tier`: 0/1/2)         • 公開版主 Audit Log    │
│  • append-only `ops` 表（保留 Credible Exit）    • SSR / OG 預覽資料      │
└────────────────────────────────────┬────────────────────────────────────┘
                                     │ 按需觸發驗證（僅回傳 trust_tier）
                                     ▼
┌─────────────────────────────────────────────────────────────────────────┐
│            Verification & Nullifier Service (獨立隔離邊界)               │
│  • Lv.1: SMS OTP + VoIP 風控雜湊去重                                     │
│  • Lv.2: 護照 NFC（本地 ZKP 優先／記憶體即焚）/ 未來 TW FidO              │
│  • 獨立 `verified_nullifiers` 表與 `Server_Pepper`，零持久化明文個資      │
└─────────────────────────────────────────────────────────────────────────┘
```

### 3. 三層縱深防禦與信任階梯（Trust & Anti-Sybil Ladder）

將防網軍機制拆解為「無感硬體閘門」與「兩級一人一號 Nullifier」，徹底摒棄不可靠的純軟體裝置指紋：

#### P0：全域無感硬體閘門（Client Integrity Gate）

* **機制**：抽象化為統一的 `ClientIntegrityVerifier` 介面：
  * **iOS App**：Apple App Attest（驗證正版 App 與未越獄實體硬體）。
  * **Android App**：Google Play Integrity API（門檻設為 `MEETS_DEVICE_INTEGRITY` 兼顧相容性）。
  * **Web 端**：Cloudflare Turnstile（無感人機驗證）。
* **觸發時機**：僅在「註冊 / 登入換取 Session」及「敏感操作（綁定門號、證件驗證、開立看板）」時執行，日常發文與互動憑已驗證的 Session 放行，確保零延遲。
* **合規要求**：所有拒絕或降級皆附明確 `reason_code`；非硬體驗證環境（如 Web 或未內建 Play Services 的裝置）提供可預期且明確標示的低信任路徑，不靜默封鎖。

#### 帳號信任等級（Account Trust Tiers）

全站不持久化儲存任何真實姓名、身分證號、護照號碼或手機門號明文，僅在獨立驗證服務（Verification / Issuer Boundary）中提取穩定唯一識別值（或驗證本地 ZKPassport 證明輸出之 scoped commitment），計算帶域分離前綴之單向雜湊並存入獨立的 `verified_nullifiers` 表：

$$\text{Nullifier} = \text{HMAC-SHA256}(\text{Server\_Pepper},\; \text{"elix:nullifier:v1:"} \parallel \text{Source} \parallel \text{":"} \parallel \text{Normalized\_Unique\_ID})$$

* **Lv.0：一般訪客（Passkey / Email / OAuth，10 秒開通）**
  * **權限**：全站可讀、按讚、追蹤，可在「完全開放看板（`min_post_tier = 0`）」留言。
  * **限制**：無法在真人看板發言；Email OTP 僅屬 `Lv.0`，不視為真人驗證；討論串預設提供「一鍵只看真人留言」過濾器。
* **Lv.1：基礎真人（實體電信門號 Nullifier，20 秒完成）**
  * **機制**：簡訊 OTP 驗證，後端過濾 VoIP 虛擬號段與接碼平台，以域分離門號雜湊強制「一號一帳」。明文門號驗證後即焚、不寫入 DB 與 Log。
  * **權限**：解鎖全站 80% 的「一般真人討論版（`min_post_tier = 1`）」發言權。明確標示為門號驗證層級，與證件級唯一真人區隔。
* **Lv.2：強驗證真人（晶片護照 NFC / TW FidO Nullifier，60 秒按需觸發）**
  * **機制**：手機 NFC 感應晶片護照（優先沿用本地 ZKPassport 證明使原始晶片資料不離機；若採後端驗證路徑或未來串接 TW FidO / MobileMoica RP，則於獨立驗證服務記憶體內核驗後即焚），寫入證件域分離雜湊，強制「一證一號」（支援 **90 天冷卻期**的帳號轉移機制，轉移完成後舊帳號自動降級為 `Lv.0`）。
  * **權限**：解鎖「高敏感專區（政治、財經、專業領域，`min_post_tier = 2`）」發言權、開立新看板（當版主）、發起全站投票，並獲得顯眼的「匿名真人徽章」。

### 4. 核心產品功能轉譯（Product Design Principles）

1. **漏斗倒置（Value First, Friction Later）**：
   * 外部連結點開直接閱讀全文與討論串，不擋登入牆。
   * 只有在用戶點擊受保護看板的「回覆/發文」時，才彈出對應等級的驗證引導；若用戶正在電腦前或手邊沒護照，支援「先存為短時效暫存草稿 → 掃碼手機補驗證後自動發布」（草稿於發布或 TTL 到期後自動刪除，並於介面明確告知暫存狀態）。
2. **演算法透明與可帶走的帳號（憲章 V2.0 精神落實）**：
   * 首頁明確提供「純時間序」與「真人熱度」切換，拒絕黑箱降觸及。
   * 每個看板內建公開的「版主治理日誌（Audit Log）」，刪文、鎖文與處置原因全站可查。
   * 隱藏多節點與聯邦設定，全站集中於單一官方廣場；在帳號設定中明確標示 `hosted_custody` 託管狀態，並保留「匯出我的所有文章與未來 `did:elix` 金鑰主權移交」的 Credible Exit 路徑，兌現「帳號與內容永遠屬於你」的承諾。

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
  * **Web**：在註冊與登入表單接入 Cloudflare Turnstile。
  * 統一回傳可觀測之 `reason_code` 並保留 Web / 低信任降級路徑。
* [x] **清理舊版 UI 複雜度**
  * 隱藏多 Relay / Host 選擇器、1:1 加密聊天室（Messenger）、ActivityPub / Nostr 聯邦設定與本機復原／皮夾欄位，集中所有早期流量於單一官方廣場（預設啟用 `ANSIBLE_V3_THIN_CLIENT=true`）。
  * 修復中文介面殘留英文與協議術語的 i18n 問題（V3 發文與開版表單、舊版開版／發文表單與 Web 繁中介面）。

### Phase 2：信任階梯與低摩擦驗證漏斗（Next — 目標：第 3～4 週）

**核心目標：** 上線 Lv.1 手機門號去重與 Lv.2 按需護照驗證，讓「真人討論區」的差異化價值真正可用。

* [x] **後端 Nullifier 去重引擎與隔離資料庫改造**
  * 在獨立 Verification / Issuer 邊界建立 `verified_nullifiers` 資料表（`nullifier_hash`, `source`, `tier`, `account_id`, `bound_at`, `cooldown_until`, `status`），實作記憶體即焚與域分離 `HMAC-SHA256` 雜湊邏輯。
  * 實作「同證件轉移帳號 + 90 天冷卻期」狀態機，轉移完成時原子化將舊帳號降級為 `Lv.0`，並明訂撤銷／停權行為。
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

### Later（PMF 驗證後再行重啟的技術儲備）

以下模組已完成底層設計或部分實作，在產品達到穩定活躍用戶規模前維持凍結，隨時可作為進階功能解鎖：

1. **台灣在地官方憑證擴充**：待外部合作審批完成後，將 TW FidO / MobileMoica 接入 Lv.2 Nullifier 驗證源，讓沒有護照的台灣用戶也能用自然人憑證取得 Lv.2 資格。
2. **自主權升級（Credible Exit & Self-Custody）**：開放進階用戶匯出所有文章與 `did:elix` 私鑰／輪換控制權、切換為自管簽章模式（`self_custody`）、或遷移至自建的第三方 Relay 節點。
3. **跨協議橋接與聯邦**：重啟 `did:plc`（Bluesky Bridge）、ActivityPub 與 Nostr 互通，以及多 AppView 擴展架構與外部節點 `constitution_compliance` 標示。

---

> **治理與憲章狀態註記（Constitution V2.0 Alignment）**  
> 本架構（V3）不再以非正式覆寫備忘繞過憲章，而是依 **2026-12-09 正式修訂之 [Tris-Aura / Elix 工程憲章 V2.0](superpowers/specs/2026-05-24-tris-aura-engineering-constitution-design.md)** 運作：明確授權 `hosted_custody`（後端代管與代簽 `did:elix`）、公開討論區 Stateless Thin Client、P0 `ClientIntegrityVerifier` 與三層 Nullifier 信任階梯，同時嚴格維持零明文個資儲存、私密內容 fail-closed、公開治理透明與 Credible Exit 可退出性。
