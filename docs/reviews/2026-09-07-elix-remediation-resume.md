> **2026-09-07 resume 後更新：以下內容為舊 suspend checkpoint，不是目前狀態。請先讀 [最新修正與驗證結果](2026-09-07-elix-remediation-results.md)。主要修改與本機回歸已完成；S1 狀態新鮮度後續亦已補上，請再讀 [見證協定結果](2026-09-07-elix-authority-witness-results.md)；實機驗收仍未執行。**

# Elix 修正續作紀錄 — suspend checkpoint

使用者要求修好 S1–S5、完成 U1–U5 並通過測試；之後要求先收尾一段，讓電腦 suspend，等明確 resume 再繼續。**目前只完成部分實作，整體任務未完成，禁止宣稱十項已修完或所有測試通過。** 未 commit、未部署、未提交審查。

## Constitution Review

已讀取 `docs/superpowers/specs/2026-05-24-tris-aura-engineering-constitution-design.md` 與 compliance review。延續本機身分保管、可逆公開揭露、獨立驗證、可攜與使用者可理解狀態；尚不能宣稱全面合規。計畫：`docs/superpowers/plans/2026-09-07-security-ux-remediation.md`。原始 findings：`docs/reviews/2026-09-07-elix-security-product-ux-review.md`。

## 工作區界線

- branch `prod`, 起點 HEAD `a4bbaeb`。大量既存 dirty / untracked（政府憑證、MyData/TWDIW、原生 bridge、Relay federation 等）必須保留。初始 tracked diff 備份 `/private/tmp/elix-before-remediation.patch`。
- 本次沒有 stage/reset/commit；請逐檔比較 baseline，不能將所有 dirty 視為本次產物。
- 記憶僅用於背景：MEMORY.md 1455–1470，rollout `01a07727-a733-71a3-be1d-7764dfb8e6e1`。最終回答需 memory citation（若延續使用）。不能更新 memory，使用者沒有要求。
- 使用者沒有授權 subagent，不要 spawn。

## 實作狀態與續作重點

### S1 — AppView 作者綁定與 WebAuthn

新增 AppView `identity/{did_elix,anchor_encoding,chain_verifier}.ex`：從 Relay 現行純驗證邏輯抽取命名空間副本；完整 genesis self-certification / 連續 CID / 每次舊 authority 與新 key signature、devices attestation。新增 `ingest/author_verifier.ex`，Folder 改呼叫。加入與 Relay 相同的 `wax_ ~>0.7.0`（mix.exs/lock）。

- 原本 arbitrary supplied pubkey 路徑改成 authority key 必須來自有效 did:elix chain，或自認證 Ed25519 did:key。
- Missing/invalid `anchor_expires_at` 改 fail closed；Relay OpsController 現在附 `identity_chain`、cache expiry。
- Web proof 改驗 DID 簽署 delegation、attestation SHA256 綁定（包含真正 COSE public key）、credential id、origin/rp、action、時間、operation hash、payload hash、完整投影 payload，最後 Wax 驗實際 assertion/UP/UV。
- Relay publication challenge 改 `sha256("elix.web-publication.v1\0" <> operation_hash)`；signed operation 本身 nonce 應足夠隨機。
- Relay WebauthnCredential 新增 delegation map + registration_attestation；migration `20260907000000_bind_web_credential_authority.exs` **尚未執行**。
- Flutter `sync_capability_service.dart` enrollment 新增 signed origin + attestation_sha256；Relay finish_registration 驗綁定並保存原 delegation。
- 舊無完整 delegation 的 credential 不能發文；需要補齊使用者可理解的重新登記遷移入口／錯誤處理，不可靜默壞掉。

**尚未完成／需要深入驗證：**

1. 真實註冊 → signed operation → assertion → Relay → AppView integration fixture；bad DID/key/attestation/scope/origin/challenge/payload/expired/no-expiry 全部負例。原漏洞 probe 需更新後重跑。
2. AuthorityVerifier 目前允許有效 chain 任一歷史 key；必須處理 key epoch / rotation 歷史重建與已失效 authority 使用限制，不能把任意 backdated content 視為最新授權。鏈可驗證仍無法保證惡意來源未隱藏 successor，需要明確 freshness trust boundary。
3. Relay 現附 current public_key_hex，AppView 實際以 chain 驗歷史 key，但 row provenance 仍可能記 current key。需保存真正驗過的 key/algorithm。
4. canonical_author_did / migration projection 仍是來源宣告，需 dual-signed migration evidence 綁定或拒絕未驗的改名投影；不要破壞舊 DID 歷史。
5. did:plc / legacy 沒自認證證據會 fail closed；需實測現有遷移路徑與可用性，不能僅讓既有功能停擺。
6. 複製純 chain code 要 conformance tests，與現有 dirty Relay resolver保持一致。
7. `Wax.Utils.CBOR.decode` remainder / native base64 padding / COSE keys 實際格式要測；`nonce` threshold 新要求需與 frontend operation builder一致；`operation.type` / `payload_hash` 是否正確以真 fixture核對。
8. AppView tests 原本大量使用 arbitrary did:key:alice + random key；需改成真正自認證 fixtures，不能在 production 加測試 bypass。所有投影／follow／migration tests重跑。
9. 新 mix deps.get 報既有 plug/postgrex security advisories；log保留。確認是否影響此任務範圍，再決定修版本，不要忽略或臆稱已修。

### S2 — Android backup domain

`android/app/src/main/res/xml/{backup_rules,data_extraction_rules}.xml` 的 ansible.db / -shm / -wal 改 `domain="file"`，與 SQLite path實際吻合。待 XML policy 回歸測試確認 cloud/transfer/legacy 都涵蓋。

### S3 — OID4VP 真驗證與硬體 signer

新增 `services/wallet_credential_verifier.dart`：trusted did:web issuer HTTPS DID doc / assertionMethod / controller / Ed25519 multikey、DI proof hashData；issuer同源status endpoint，unknown/revoked/network error fail closed；禁 redirect、response limit和timeout。

`Oid4vpPresentationService.forWallet` 配入真 crypto verifier + status；`VcPresentationService` 新 optional async verifier。`LocalVpProofSigner` 改 active CanonicalIdentityStore/IdentityKey（硬體 P256與明確軟體 Ed25519），不再讀PLC/legacy raw key；DI hashData，P256 DER → r||s，套件 ecdsa-jcs-2019 / eddsa-jcs-2022。

待辦：以真實 Ed25519/P256 fixtures驗簽、altered credential／wrong issuer／revocation／network failure；檢查 proof verificationMethod 與 DID doc實際key id一致；狀態格式與Go issuer endpoint核對。JCS numeric支援刻意保守：拒绝非整數或>2^53-1，需明確unsupported訊息。檢查 key rotation race（目前 signer在簽前load active身分，但未釘選prepare時public key）。檢查其它 syntactic verifier呼叫是否同一風險，不能泛稱全部 Wallet都已修。

### S4 — consent與實際封包

`VcPresentationService` 支援 sign:false prepare，再signPrepared。OID4VP新增 PreparedOid4vpPresentation 保存 immutable JSON字串，TTL5min / one-use；approval固定credential id，再驗status與credential原文相同；最後才簽。

Consent screen production service先prepare，顯示完整實際presentation JSON和whole-VC correlation文案，未prepare不能approve；取消無send。Request parser限制單descriptor與client_id/response_uri同origin。

待辦：真widget測試顯示完整額外claims、取消無簽無網路POST、顯示與POST一致、TOCTOU更換credential/revocation、expired consent、target origin mismatch、request重播。Request object nested maps仍需檢查immutable與直接constructor繞過parser。非production fake approver仍走既有approve以保留注入測試，但真使用入口不可繞prepare。

### S5 — 復原狀態

SharedPreferencesRecoveryReadinessStore key scope = SHA256(DID + algorithm + publicKeyHex)；不採用無法歸屬帳號的舊global flag。區分 generated / saved，生成後不再說可復原。IdentityBackupScreen增加使用者明確保存確認，Settings標籤改已產生。

待辦：Settings目前仍只用hasBackup()，需完整generated/saved狀態並避免讓硬體nonexportable路徑誤入raw backup；store多次load scope的race，markSaved應釘同scope與timestamp；screen async錯誤處理。DID切換、同DID rotation、generate不等於saved／recovery tested、clear、舊flag隔離 tests。更新既有expect old文案的widget tests。

### U1–U5 — frontend部分

- 新 discover route `#/discover?q=`、adapter searchActors + `/api/v1/search` or explore、renderer people/boards/posts。
- searchbox div→form；submit導向discover；desktop Discover/notifications可點，mobile新增第五格Discover。
- public board清單不再稱已訂閱，部分policy文案改看板規則。
- login加Open Elix深連結 + installation link，poll成功回原hash route（storage key elix.login.return_route）。
- en/zh privacy絕對文案與scope labels改寫；CSS mobile nav≥11px、footer12px、FAB深色前景、pk-pill fit-content。

待辦：

1. `safeApprovalLink`目前只核對scheme/path/challenge_id或challenge；核對真實query key，並限制relay/origin到trusted challenge資訊。不能接受惡意連結；本機mobile實測。
2. forum_ui_app global replace在多個loadCurrentRoute前插入routeHash/storage語句，要逐scope檢查沒有覆寫return route或未初始化引用；handleSubmit cleanup與mock root支援。
3. discover後端API實際路由/response shape、posts body轉換、空query people recommendations、partial failure、XSS/encoding。
4. CSS檢查實際classes和computed styles；320/390/1440 screenshots、keyboard、contrast、touch targets，不以source tests取代render QA。
5. 多語系新key fallback與其它locale舊privacy文案；app mobile/desktop相同風險也核對。
6. **npm test當前會失敗**，第一個old expectation `/已訂閱看板/`；需更新真行為測試並跑全套，不可只改assert讓錯誤消失。

## 已做的 checkpoint 檢查

- Relay `mix compile`: exit0，既存warnings。
- AppView `mix compile`: exit0，依賴/既存warnings；新程式語法編譯成功。
- Flutter `test/oid4vp_presentation_service_test.dart` + `test/vc_presentation_service_test.dart`: **11 passed**（既有fakes，不能視為新安全負例已覆蓋）。
- Dart針對8檔 analyze：無error/warning，但有**15項curly_braces lint info**待修，exit1。完整log保存。
- Dart8檔format完成。
- 證據logs已複製至 `docs/reviews/evidence/2026-09-07-elix/remediation-checkpoint/`。
- 原audit baseline frontend tests129 ok，Flutter58 tests、Go三package通过，僅供baseline，不是本次修正結果。

## 暫存服務與resume

- 本次專用 PostgreSQL `/private/tmp/elix-remediation-pg`, user elix_test, localhost55437 已 `pg_ctl -m fast stop`成功。
- 尚未create/migrate任何本次測試DB。resume時重啟：
  `pg_ctl -D /private/tmp/elix-remediation-pg -l /private/tmp/elix-remediation-postgres.log -o '-h 127.0.0.1 -p 55437 -k /private/tmp' start`
- 每個Phoenix服務測試設定可用 POSTGRES_USER=elix_test POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=55437 POSTGRES_DB=獨立測試名 MIX_ENV=test，然後mix ecto.create / ecto.migrate / targeted tests，最後停server。
- Flutter/cache、Mix TCP lock / DB需require_escalated；已允許過，但依工具實際審核處理。No production操作。
- 所有此次compile/test命令已完成；無需持續背景工作。使用者明確resume後再繼續，不設automation。
