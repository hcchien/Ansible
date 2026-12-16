# Elix 共識與歧異 P0 驗收紀錄

2026-12-15 · [待辦 01–06](../../docs/superpowers/todos/2026-12-15-elix-consensus-and-disagreement.md) · [PRD v0.1](../../docs/superpowers/specs/2026-12-15-elix-consensus-and-disagreement-prd.md)

**僅限合成資料。** 本目錄不接正式流量。可直接用 [mock.json](mock.json) 開發畫面。啟用真人回應前，必須解決下列接入、金鑰與發布阻塞。

<a id="p0-1"></a>

## 01　舊版報告

[Web](../../ansible_distribution_frontend/src/forum_page_renderers.mjs) 與 [Flutter](../../ansible_node/app/lib/screens/deliberations_screen.dart) 僅在 aggregate_only 顯示最高整體同意率，分母為同意加不同意。接近各半沿用 PRD 的 40–60% 含等號，先篩選再取最多三項。三色分布條仍呈現含跳過的所有回應。人數不足或狀態未知不顯示兩個排行。中英文均取消跨群推論。既有歷史票、API 欄位名、舊版匯出權限不變。既有彙總仍不具新版逐格保護。

<a id="p0-2"></a>

## 02　V3 實際接入與決策

在臨時 PostgreSQL 以 Plug.Test 呼叫 Relay Router。使用合成 WebAuthn 簽章與測試完整性設定，未使用正式帳號、實機裝置認證或線上代理。見 [同憑證登入](../../ansible_relay/phoenix/test/v3_passkey_auth_test.exs) 和 [板規與跨版本測試](../../ansible_relay/phoenix/test/v3_direct_content_test.exs)。

| 路徑 | Web | App | 決策 |
|---|---|---|---|
| POST /api/v3/auth/passkey/login/{options,verify}、GET /api/v3/auth/me | httpOnly elix_session | iOS bearer | 同憑證先後登入均 200、相同 did:elix、保留有效 Lv.2。登入不能取代作答時資格檢查 |
| GET /api/v1/forum-host/boards/:board_id/deliberations | 公開 200 | 同一路徑 | 可沿用 hosted_board_id，禁止用 App 本機 ID。公開可讀不表示有寫權 |
| POST /api/v3/content 建立討論串 | 403 → 201 → 403 | 403 → 201 → 403 | 使用不同測試帳號避免限流。Lv.0 不符合此板，授予 Lv.2 及指定屬性後成功，只撤銷屬性即拒絕。需同時核對有效等級、屬性、禁言與狀態 |
| v1 POST 建立、PUT vote、POST responses/mine、DELETE vote | 單帶 V3 cookie 均 401 | 單帶 V3 bearer 均 401 | 在解析目標之前拒絕，測試未寫入舊票。撤銷屬性後也不能靠 V3 憑證撤回舊票 |
| v1 POST 建立帶新版 mode、PUT 混用 box 與 stance | 422 | 同一控制器 | 拒絕降級。v1 不查新版表，也不將舊票匯入新版 |

[Web 舊客戶端](../../ansible_distribution_frontend/src/forum_host_client.mjs) 送明文 stance，舊 Web 使用 VerifyWebSession 與 forum:post。舊 App 簽署包含 stance 的 intent。[控制器](../../ansible_relay/phoenix/lib/ansible_relay/web/controllers/forum_host_deliberation_controller.ex) 兩路撤回都查發文權。**阻塞**：不能將 V3 session 當成 v1 權限，也不能沿用舊簽章格式或要求降級後重新升級才能撤回。

新版選擇獨立 V3 路由，保留 v1 給舊模式。hosted_custody 使用 Web 同源 cookie 加 CSRF 保護或 App bearer。既有 self_custody 需另外驗證綁定動作、目標、密文摘要、版本與 intent 的簽章，完成之前不提供該寫入路徑。不得自動切換託管。授權端驗證真實帳號、板與議題關聯及當下資格。本人撤回僅核身、歸屬、期限與版本，降級、停收及限流均不阻擋。公開陳述須走 V3 當前版本簽章與刪除墓碑。

<a id="p0-3"></a>

## 03　分析與示範

執行 `node tools/consensus_p0/demo.mjs` 可比較內部與公開 JSON。[cases.json](cases.json) 各方三個數依序為同意、有效、參與，其餘為跳過。前八列依 PRD 順序，第九列為可安全公開基準，第十、十一列為全體一致、僅一人反對。[fixtures.mjs](fixtures.mjs) 產生具 Lv.0 作者的陳述與逐人合成答案。

| 例 | 內部 | 公開 |
|---|---|---|
| 9 | 甲乙各 30/40 同意 | 共同認同，整體 60/80 |
| 7 | 30/40 同意，乙只有 9 人 | 隱藏分類與數字 |
| 1 | 31/40 同意，兩方都達 75% | 反對格為 4、5，隱藏分類與數字 |
| 10、11 | 40/40、39/40 同意 | 同樣隱藏，不能區分兩例 |

[analysis.mjs](analysis.mjs) 的輸入是單議題同一截止點的現行資料，呼叫端負責先完成版本仲裁、到期與禁言判斷。每個 key 一筆，answers 依陳述 ID 索引，拒絕重複 key。eligible 表示目前仍合板規，tier 分別記在帳號和每一答案。強驗證須兩者均為 2，立場題獨立判定，未答與跳過皆不分組。僅計已接受且未撤回項目。N 含跳過，不含僅答立場者。q、coverage、skip 為整數百分比，零分母為 null。門檻與排序比較用未四捨五入的分數。共同認同和反對合列，保留方向，同分依 E 降冪、ID 升冪。內部 cells、score 和排名不可序列化給外部。

<a id="p0-4"></a>

## 04　公開判定表

[disclosure.mjs](disclosure.mjs) 與 [預期輸出](public.json) 採保守策略。一句任一受保護格有風險，兩樣本該句一起隱藏。可能少顯示部分整體結果。T 與 G 各取板規及 30、10 的較大值。

| 欄位 | 允許公開 | 受抑制 |
|---|---|---|
| mode、algorithm_version、cohort、as_of、status | 只用指定方法、樣本、快照時間與五種狀態 | 不以查詢時間冒充更新時間，故障不補零 |
| statement_id、順序 | 已接受公開項目，依 ID 穩定排列 | 移除已撤項，不能用內部名次、截取前幾項或順序洩漏 |
| participant_count | 該樣本 N 達 T，且至少一項可公開 | null |
| agree、disagree、pass、E、R、q、涵蓋與跳過率 | N、E 達 T，涵蓋至少 30%，跳過至多 40%，且通過下列所有交叉檢查。僅送三項計數，其他由安全分母推算 | 該句三欄 null，其他不送 |
| groups、未分組餘數 | 甲乙各 E 達 G，僅送 side、agree、decisive。先驗證聯立後可推算的餘數 | 雙方一起 null，不送未分組細項 |
| classification、reason_codes | 僅以可安全呈現的群體推論，涵蓋不足不宣稱跨立場 | 分類 null，統一 privacy_suppressed，不指出哪方或哪個選項少 |
| different、樣本差距 | 雙方樣本都可公開，精確差距 ≥15 個百分點為 true | null，不替換預設樣本 |
| 個人答案、鍵、資格、內部摘要 | 永不公開 | 不建欄位，拒絕任意篩選與矩陣 |

- 分別檢查強驗證、全部扣除強驗證後的集合。每一集合按甲、乙、未分組交叉同意、反對、跳過、未作答。非零格須達 G，有回答的組別須同時有同意與反對。兩個樣本對同一鍵的立場或回答不相容時整句不發。兩樣本完全相同可發，僅差一人不可發。
- 逐句對照每個曾公開版本，包含後來撤下者。各樣本與差集中的每種非空轉移及非零格差均須 ≥G，故即使湊足十人，淨差一人仍不發。相同值可沿用。結案批次不足且舊版經確認仍安全時，close 保留整對原時間與 pending_changes，提示「未含最後一批變動」。撤回、資格變動或隱私事件立即撤掉舊快取並禁止沿用。無安全結果就維持抑制，結案不豁免。
- **阻塞**：本地 oracle 只用合成快照模擬歷史。不可持久化該逐人歷史，尤其撤回後不可還原舊答案。正式發布須實作不保留可還原舊值的變更計數與跨版本稽核，無法證明安全就停止重發。須驗證跨句組合及所有快取、分享、SSR 和匯出無旁路。此規則未提供形式化差分隱私保證。

<a id="p0-5"></a>

## 05　契約與模擬資料

[contract.mjs](contract.mjs) 輸出 17 個 JSON Schema draft-07 物件，可用 `node demo.mjs schema` 取得 JSON。下列為目標介面，尚未掛入 Router。B 為 `/api/v3/boards/:board_id/deliberations`，I 為 `B/:id`，S 為 `I/statements/:sid`。公開頁為 `/boards/:board_id/deliberations/:id`。

| 方法與目標 | 輸入 | 成功 |
|---|---|---|
| POST B | Create，UTC 截止須在未來 90 日內，至少三句種子，HTTPS 公開來源不得抓取 | 201 Topic，原子發布 |
| GET B、GET I | 公開 | 200 Topics、Topic |
| POST I/statements | Propose，同板公開來源 | 201 Statement |
| POST I/response-key | 已登入、當次授權 | 200 Key，no-store |
| PUT S/vote、DELETE S/vote | Vote、Withdraw。立場題同路徑 | 200 Receipt，version 為新的現行版本 |
| DELETE S | WithdrawStatement | 200 Receipt，撤立場題凍結並撤跨立場結果 |
| POST I/responses/mine | Mine，重新授權須綁定本次公鑰及 nonce | 200 Private，no-store。本人 JSON 匯出在端上解密組合 |
| GET I/report | cohort 預設 verified_human，另可用 all_accounts | 200 Report，只讀已發布安全快照 |
| POST I/exports | Export，受 export_mode 約束 | 200 Report，只允許安全彙總 |
| POST I/moderation | Moderate，須具板務權限、理由和正確版本 | 200 Receipt，公開稽核不得帶個人票 |

collecting → freeze → frozen → publish → published → archive → archived。截止自動停收，結算安全才發布。review_release 限複核中，reject_duplicate 與 restore 只改普通陳述，不轉移票。治理狀態與報告狀態獨立。[mock.json](mock.json) 提供 ready、insufficient、under_review、recomputing、unavailable。後三者不下發舊項目。舊客戶端遇到新版僅取 Legacy 的升級提示與公開連結，無舊排行或提交入口。

Error 有 code、retryable、next_action。401 login_required／reauth_required，403 tier_required／board_restricted／export_disabled，404 not_found（含跨板），409 stale_vote_intent／stale_version 帶 current_version、deliberation_closed、duplicate_statement 帶 statement_id、intent_reused，422 invalid_statement／invalid_cohort／encrypted_response_required，429 rate_limited 帶 retry_after 秒，503 analysis_key_unavailable／qualification_pending。v1 仍沿用 error 字段。相同主體、目標與 intent_id 只接受相同內容重試，回原收據。不同內容拒絕。supersedes 初值 0，改答與撤回須匹配當前版，撤回留版本防重放。遇衝突先重新讀本人版本，不自動覆寫。這些交易語意由 P1 實作。

<a id="p0-6"></a>

## 06　受限回應資料流

```mermaid
flowchart LR
  C[Chrome 或 Dart] -->|登入、議題、臨時公鑰| A[授權端]
  A -->|議題參與鍵、統計公鑰、key_id| C
  C -->|固定長度加密封包| R[一般服務]
  R -->|參與鍵、目標、版本、密文| S[獨立統計程序]
  A -->|資格事件及完整對帳| S
  A -->|一次性本人授權| S
  S -->|以本次公鑰重新加密| C
  S -->|通過抑制的快照| P[公開讀取]
```

圖中發布為目標邊界。原型僅以 probe 驗證內部樣本數，另用合成資料測公開規則。見 [Chrome](browser.mjs)、[Web Crypto](web.mjs)、[Dart](../../ansible_node/app/tool/consensus_p0.dart)、[統計程序](stats.mjs) 與 [往返測試](crypto.test.mjs)。

- 授權端以獨立隨機 HMAC-SHA256 金鑰對 JSON 陣列「用途域、議題、DID」產生參與鍵。統計程序只收該鍵、eligible、tier、version、expires 和回應相關資料。事件忽略舊版，完整對帳缺人或落後、距上次完整對帳超過 60 秒或資格到期即停寫與停發。測試以呼叫完整掃描模擬定時器，漏送停權後由下輪補正。
- 選項 agree、disagree、pass 各為單一位元組 0、1、2。X25519 臨時交換、HKDF-SHA256（32 位元組零鹽）、AES-256-GCM（12 位元組隨機 IV，16 位元組標籤）。info 與 AAD 同為 UTF-8 的 `elix:consensus:v1:議題/陳述/參與鍵/新版本/key_id`，識別碼段不得含斜線。box 為標準 Base64 公鑰、IV、密文連標籤。本人讀回改用 `elix:consensus:v1:mine/議題/陳述/nonce/版本`。授權端簽發 30 秒一次性授權，綁定本人、目標和臨時公鑰。替換公鑰、換人、重放、跨人密文、舊金鑰均拒絕。
- 子程序內產生不可匯出的統計私鑰，輪替時先全部重封再切換，銷毀後清除記憶體引用並拒絕讀寫及再次產鑰。測試結束終止子程序。**阻塞**：模擬重新授權與受信 IPC 未串正式核身、事件簽發與排程。程序隔離尚無正式 IAM、KMS、金鑰來源驗證、備份銷毀證據或記憶體清零保證。不得將測試探針、金鑰或內部計數接到公開 API。正式實作須在結案 90 日內接受撤回，期滿銷毀索引、個別回應與解密能力。

## 重跑與結果

2026-12-15 本機執行。Node 26、Flutter/Dart、Chrome、PostgreSQL 18。使用既有 App 依賴，Relay 需已遷移的隔離測試庫。測試套件及開發用套件均未加入正式應用依賴。

```bash
(cd ansible_distribution_frontend && npm test)
(cd ansible_node/app && flutter test --no-pub test/deliberations_screen_style_test.dart &&
 dart analyze tool/consensus_p0.dart test/deliberations_screen_style_test.dart lib/screens/deliberations_screen.dart)
(cd ansible_relay/phoenix && MIX_ENV=test mix test test/{v3_direct_content,v3_hosted_custody,v3_passkey_auth,v3_qualification_lifecycle,forum_host_deliberations}_test.exs)
cd tools/consensus_p0
node demo.mjs
deps=$(mktemp -d)
npm install --prefix "$deps" --ignore-scripts ajv@8.17.1 ajv-formats@3.0.1 playwright-core@1.66.0
NODE_PATH="$deps/node_modules" node validate.mjs
NODE_PATH="$deps/node_modules" P0_CHROME=1 node --test *.test.mjs
```

Web 全套通過，Flutter 4 項通過，Dart 指定檔案無問題，Relay 26 項通過，原型 20 項通過，17 份 schema 編譯及正反例驗證通過。不設 P0_CHROME 時改用 Node Web Crypto。未進行正式部署、實機完整性認證、正式授權或 P2 驗收。

## Constitution Review

依[憲章](../../docs/superpowers/specs/2026-05-24-tris-aura-engineering-constitution-design.md)和[合規檢視](../../docs/superpowers/specs/2026-05-24-engineering-constitution-compliance-review.md)沿用 PRD 八項審查。託管與自持分離、不得降低既有保障。Lv.0–2 僅用當下合格與必要級別。公開陳述與端上加密的受限回應分開，不引入證件、原始供應商資訊、使用者私鑰或新身分 nullifier。保留既有完整性檢查與原因碼、板務稽核、免登入閱讀、本人撤回與匯出。只適用第一方公開板，未改全站排序或聯邦。以上驗收僅涵蓋 P0。
