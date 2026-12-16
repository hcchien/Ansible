# Trusted Chain 合成驗收紀錄

2026-12-15 · [PRD `14–17](../../docs/superpowers/specs/2026-12-15-elix-consensus-and-disagreement-prd.md) · **iOS、Android 均停發，未掛正式路由**。只接受測試目錄中的 did:example 主體。手機、Web 和伺服器各自測試，未串成實機流程。

## TC01

[API、VC、狀態及公開投影的 JSON Schema](contract.mjs) · [欄位反例](contract.test.mjs) · [Issuer](../../ansible_issuer/go/internal/trustedchain/engine.go)

| 角色 | 可見資料 | 權限 |
|---|---|---|
| Lv.0 或 Lv.1 本人 | 進度、申請代碼、短效碼、有效期、本人 VC、公開選擇 | 重新授權後申請、取消、確認、換機、隱藏、撤銷 |
| 有效 Lv.2 見證人 | 掃碼時的申請人 handle、核對碼、本人占用數與私人收據 | 各自同意、拒絕、憑自己的收據撤回。無另一位資料 |
| 隔離驗證服務 | 驗證目錄、加密狀態、用途代碼 | 核對、去重、簽發、撤銷與清除。內部仍有關聯風險 |
| Relay | 本次查詢 DID、隨機挑戰、簽章、版本、可見性、期限 | 查證後只投影自願公開且有效的徽章 |
| 訪客、一般管理員、Web | 社群見證或空物件 | 無反查、無 VC、無裝置或關係存取 |
| 看板、審議、推薦、品味配對 | 不提供 CV 欄位作為決策輸入 | 不改 trust_tier、票權、排序或配對 |

隔離目錄須對護照 NFC、台灣 FIDO、雙重資格、換 DID 提供相同的可信主體代碼。按來源產生的既有 nullifier 不足以證明同一人。測試以合成目錄提供對照，無法判定即不簽發。TestSubjectAndChallenge、TestLastSeat 驗證同主體不得自證、重複占第二席、換來源重置上限或取得舊收據。尚無真人跨來源對照能力。

| 原狀態與事件 | 結果 |
|---|---|
| 無 → 本人同意 | pending 24 小時，裝置占位，換碼或 120 秒後舊碼失效 |
| pending → 首次雙方確認 | 預留一席至原截止。取消、失格、撤回或逾時即釋放 |
| pending → 第二次雙方確認 | 再查兩位不同 Lv.2、無序組合、裝置與各十席上限。交易內簽發，active 180 天，預設隱藏 |
| active → 見證自然到期、狀態不明或本人停權 | review 隱藏最多 7 天，原主體恢復後重查，仍需重新同意展示 |
| active 或 review → 撤回、撤銷、刪帳、見證轉移或複核逾時 | cooldown 30 天，立即失效，保留雙席、組合與裝置，清除控制人及收據 |
| 本人升 Lv.2 或 VC 自然到期 | 終止並釋放，無自動續期 |
| active → 原機授權轉移 | 新機重驗，舊機冷卻 30 天，效期不變。遺失走撤銷冷卻後重新見證 |

[加密 API](../../ansible_issuer/go/internal/trustedchain/api.go) 的前綴為 `/trusted-chain/v1/`。下表為加密內文，target 為不透明 token。所有回應 private, no-store。只在測試注入通道，缺少驗證通道即拒絕。正式 V3 尚需處理 GET、DELETE 的加密內文穿越代理與重放保護。

| 方法與路徑 | action | 額外必填 |
|---|---|---|
| GET me | me | 無，只傳 action |
| POST applications | apply | accept |
| POST applications/:id/challenges | challenge | target |
| POST scans | scan | target |
| POST confirmations | confirm | target、code、accept |
| DELETE applications/:id 或 attestations/:receipt | cancel 或 withdraw | target |
| DELETE me/credential 或 POST me/lost | revoke 或 lost | 無 |
| POST me/device-transfer | transfer | target、accept |
| PUT me/visibility | visibility | public |

寫入簽章採 Ed25519，簽署 Go JSON 編碼的 `["elix:cv:v1",DID,裝置綁定代碼,命令]`。命令依序為 at（Unix 秒）、action、intent_id、version、target、code、accept、public。簽章輸入省略空字串與 false 選項，線上內文仍須明傳決定與 signature。VC 按 schema 欄位順序排除 proof 後簽章。簽章與代碼使用無填充 base64url。狀態以獨立簽章驗證原始陣列，最長 15 秒。錯誤僅限 schema 列出的原因，涉及他人一律 cannot_complete。

## TC02

完整性用來檢查 App 執行環境，受保護金鑰證明本次控制權。跨重裝另評估 [Apple DeviceCheck](https://developer.apple.com/documentation/devicecheck) 的裝置位元及 [Android Device Recall](https://developer.android.com/google/play/integrity/setup) 的平台狀態。不假設永久 ID 或原子占位。合成裝置代碼無法證明平台可提供等價能力。

本次 xcdevice 未列出可用實體 iPhone，未找到 adb 或 USB Android 裝置。以下均為待執行案例，不能據此放行。

| 實機操作 | iOS | Android | 應驗結果 |
|---|---|---|---|
| 換帳號再送件 | 未測 | 未測 | 第二筆不生效 |
| 清除資料 | 未測 | 未測 | 未確認占位前停發 |
| 移除重裝 | 未測 | 未測 | 不重置名額或占位 |
| 系統重置 | 未測 | 未測 | 無法判定即停發 |
| 兩帳號同步送件及斷線重試 | 未測 | 未測 | 至多一筆，對帳無孤立占位 |
| 離線或平台異常 | 未測 | 未測 | 停發，可一般登入及重試 |
| 共用手機 | 未測 | 未測 | 保留一般使用及申訴，不揭露前人 |
| 換機、遺失或轉售 | 未測 | 未測 | 舊資格不重用，原機冷卻，可復原 |

逐平台留下系統版本、測試版號、情境、結果及原因，禁止記錄裝置 ID 或指紋。任一不確定即維持未掛載。

## TC03

[儲存層](../../ansible_issuer/go/internal/trustedchain/store.go) · [復原](../../ansible_issuer/go/internal/trustedchain/restore.go) · [測試](../../ansible_issuer/go/internal/trustedchain/engine_test.go)

- 合成小規模使用 verified_nullifiers.cv_vault 單列鎖，AES-256-GCM 綁定版本。TestPostgres 在獨立測試庫用兩個 Issuer 爭最後一席，只有一筆成功，普通角色讀取回 42501。
- HMAC-SHA256 以長度前綴與用途區隔 actor、seat、pair、device、intent。資料金鑰輪替重封整列，與索引鍵及簽章鍵分離。TestRotationAndStaleBackup、TestIntentAndPurpose 驗證換鍵、重送與版本。正式環境需 KMS 隔離，換索引鍵前停發並排空占用或驗證完整重建，禁止直接換鍵重置名額。簽章換鍵前先發布驗證鍵，保留舊公鑰至末張 VC 到期。
- 交易及對帳依注入時鐘清除短碼、逾期預留、冷卻關聯與到期撤銷引用。限流保留一小時，冪等摘要一天。TestRestoreAndPurge 以獨立版本與摘要比對最新完整密文，缺少刪除後映像即拒絕復原。正式環境須將最新檢查點獨立持久化，驗證復原及刪除後銷毀舊備份與對應資料金鑰，未完成前維持停發。

## TC04

TestSubjectAndChallenge、TestDevices、TestLastSeat 覆蓋刷新、重放、反序組合、資格中途失效、預留過期、同機競爭與第十一席。申請每小時最多六次，掃碼與確認共六十次。TestChannel、TestExplicitDecision 檢查密文、欄位與明確拒絕。簽發目前與占位同一筆本地交易。待 TC02、真實主體對照、V3 通道及跨平台占位失敗補償與斷線測試。

## TC05

TestRecovery、TestPrivacyAndRevocation、TestRestoreAndPurge 覆蓋時間表、升級、換機、遺失、停發時撤回及清除。現階段依查詢或手動 reconcile 重查目錄。待接私有失效通知、定期對帳、實際復原申訴及停機補送，驗證兩次查詢間漏接的資格變更。

## TC06

[Flutter 預覽](../../ansible_node/app/lib/screens/community_witness_preview.dart) 只在 debug 加 `--dart-define=ELIX_CV_PREVIEW=true`，由憑證頁進入。使用本機模擬另一方，測試進度、QR、核對、拒絕、逾時、收據與撤回。待串接雙機、真實申訴與 VoiceOver、TalkBack 驗收。

## TC07

[Relay](../../ansible_relay/phoenix/lib/ansible_relay/community_badge.ex) 每次以新挑戰重查，錯誤、過期、簽章不符或版本回退均隱藏。[Web](../../ansible_distribution_frontend/src/community_badge.mjs) 僅接受最小公開欄位。TestStatus 與 badge.test.mjs 驗證同意、撤回、審議及品味結果。待接正式資料來源、跨重啟版本保存、雙端資格畫面及搜尋與分享快取清除。

## TC08

| `17 驗收群組 | 合成證據 | 未決 |
|---|---|---|
| 重複、自證、重放 | TC04 | 雙機截圖重放 |
| 併發、反序、簽發中斷 | TC03、TC04 | 遠端補償 |
| 裝置、復原 | TestDevices、TestRecovery | TC02 全表 |
| 失效與權限 | TC05、TC07 | 事件漏送、重啟、實際權限回歸 |
| 關係保密 | TestChannel、TestPrivacyAndRevocation、TestPostgres、TestRestoreAndPurge | 正式網路、日誌、匯出、頁面與備份複查 |

iOS 阻塞於實機和平台占位，Android 阻塞於實機、平台服務與占位。兩者均缺端到端證據。合成回退以 stopApply、stopIssue、hide 同時開啟，維持撤回與對帳。正式環境須演練停發、清快取與復原後再決定放行。

## TC09

未招募。建議每個通過平台先招募 20 名自願申請者及 20 名獨立讀者，觀察 14 天，末筆另追蹤 24 小時。只留平台彙總，記錄 24 小時內完成數／已滿觀察期申請數、自願回報找不到第二人數／退出回報數、誤擋確認數／申訴數、復原成功數／復原申請數、正確區分 CV 與強驗證人數／受測讀者數。分母零列無資料，不建關係名冊。任一越權、重複有效或外洩立即停發並隱藏，修正複驗後才恢復。缺乏結果前保留十席、一組一帳號及 30 天冷卻。

## 重跑與結果

2026-12-15 執行以下範圍，Go 競態測試含 PostgreSQL 通過，Node 4、Relay 30、Flutter 122 項通過，數字含相關回歸測試。Node 需 Ajv 8。Go 的 CV_TEST_DB 僅指向可建立臨時角色的獨立空庫 cv_synthetic_test，未設定會略過資料庫案例。Relay 使用獨立測試庫。

```sh
node --test tools/trusted_chain/*.test.mjs
(cd ansible_issuer/go && go test -race ./internal/trustedchain -count=1)
(cd ansible_relay/phoenix && mix test test/{community_badge,v3_qualification_lifecycle,consensus,v3_direct_content}_test.exs)
(cd ansible_node/app && flutter test --no-pub test/community_witness_test.dart test/consensus_test.dart test/taste_test.dart test/v3_*test.dart)
```

## Constitution Review

沿用既有託管、完整性與資格邊界，不增加身分原件、投票權、跨站傳輸或強制徽章。合成環境無真人資料。工程憲章既有缺口仍待處理，本紀錄限於上述隔離測試。
