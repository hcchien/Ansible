# Ansible / Elix Roadmap

> **Active Single Source of Truth (V3):** Starting **2026-12-09**, the active
> architecture and execution roadmap lives in
> **[docs/ARCHITECTURE_AND_ROADMAP_V3.md](ARCHITECTURE_AND_ROADMAP_V3.md)**
> (Pragmatic Low-Friction Architecture), governed by
> **[Engineering Constitution V2.0](superpowers/specs/2026-05-24-tris-aura-engineering-constitution-design.md)**.
>
> **Last updated:** 2026-12-09 (switched active direction to V3; V2 planning
> sections below archived for historical traceability)
>
> **Keep it current:** when a V3 phase lands or a new spec/plan is added under
> `docs/superpowers/`, update both
> [ARCHITECTURE_AND_ROADMAP_V3.md](ARCHITECTURE_AND_ROADMAP_V3.md) and this
> index in the same change.

## Active V3 Execution Track（現行主線 — 2026-12-09 起）

完整架構設計、系統拓撲、信任階梯與憲章審查請見
**[docs/ARCHITECTURE_AND_ROADMAP_V3.md](ARCHITECTURE_AND_ROADMAP_V3.md)**。

| Phase | Target | Focus | Status |
|---|---|---|---|
| **Phase 1: 架構大瘦身與無感閘門建置** | Now（2 週內） | 整併 Relay + Forum Host + AppView Read Plane 為單一 Phoenix 主服務（0ms 同進程投影，消滅獨立 Relay Delta Poller）、Thin Client（移除公開討論區 Drift 同步與前端預設本地簽章，改連單一 API Base URL + `hosted_custody` 代簽 `did:elix`）、移除手機端 VC 皮夾 UI、建置 P0 `ClientIntegrityVerifier`（App Attest / Play Integrity / Turnstile）、隱藏多節點／Messenger／聯邦 UI、修補中文 i18n | ✅ Implemented |
| **Phase 2: 信任階梯與低摩擦驗證漏斗** | Next（第 3～4 週） | 獨立驗證服務 `verified_nullifiers` 域分離去重引擎 + 90 天轉移冷卻期、`Lv.1` SMS OTP + VoIP 風控、`Lv.2` 護照 NFC 單次匿名真人精靈 + 跨裝置草稿接力、看板 `min_post_tier`（`Lv.0`/`Lv.1`/`Lv.2`）與「只看真人留言」過濾器 | ✅ Implemented |
| **Phase 3: 冷啟動與公開透明治理** | Launch（第 5～6 週） | 6 個種子主題看板與歡迎討論串（`mix elix.seed_v3`）、Web SSR + 動態 1200x630 SVG OG 預覽圖、看板公開版主 Audit Log（Web + App）、聚合健康度指標（`/metrics`） | ✅ Implemented |
| **Later（PMF 後重啟技術儲備）** | Post-PMF | TW FidO / MobileMoica 接入 `Lv.2`、Credible Exit 自管金鑰匯出與 Relay 遷移、`did:plc` / ActivityPub / Nostr 聯邦與多 AppView 擴展 | 🧊 Frozen |

---

## V2 Historical Planning Archive（以下為 V2.0 歷史紀錄 — 2026-12-09 由 V3 取代）

> [!NOTE]
> 以下內容記錄 V2.0（Local-first + 自管金鑰優先）時期的規劃與已完成項目，保留作為歷史追蹤與程式碼索引；未完成之 V2 任務（含下方的 2026-09-13 App→Relay TODO）均已由 [ARCHITECTURE_AND_ROADMAP_V3.md](ARCHITECTURE_AND_ROADMAP_V3.md) 取代或移入 Later 凍結。

## Product Track（V2 產品線紀錄）

Product-priority view, parallel to the
[architecture phases](architecture/service_architecture_plan.md). Rationale:
the engineering foundation (identity/security/federation) is ahead of the
product loop — retention (notifications), safety (reporting/moderation), and
the flagship differentiator (trust-gated boards) are missing, and growth
surfaces (sharing/OG) have zero investment. PM review 2026-06-12.

### Review findings (2026-06-13) — basis for the next cycle

Two professional reviews were run against the built product; the full
documents are the reference for future implementation:

- [PM / product review](reviews/2026-06-13-pm-product-review.md)
- [UX / UI design review](reviews/2026-06-13-ux-ui-review.md)

**Convergent signal (both reviews independently):** the foundation is ahead
of the product loop — stop expanding identity/federation surface, spend the
next cycle making the network *exist, shareable, and measurable*.

Top actions distilled from the two reviews:

| # | Action | Source | Priority |
|---|---|---|---|
| 1 | **Cold-start seeding** — genesis boards, recruited founding posters, default subscriptions, guided first-session empty state | PM (highest leverage, no owner) | **✅ engineering shipped 2026-07-03** (`tool/seed_genesis.dart`, first-run auto-subscriptions, guided first session; recruiting founding posters + cadence = ops, see [runbook](operations/cold-start-seeding.md)) |
| 2 | **Outbound sharing loop** — OG meta tags + native share sheet + universal/deep links | PM | **✅ fully done 2026-07-03** — association files (AASA/assetlinks, fail-closed env-gated on relay + frontend) and the relay per-thread preview endpoint both landed |
| 3 | **Identity recovery implementation** + tested device-loss walkthrough | PM + architecture Phase 1 | Core flow ✅; veto alert UI ✅ 2026-07-03; remaining: multi-device QR approve, anchor crypto → rust, real two-device walkthrough (needs hardware) |
| 4 | **Compose-loop i18n bugs** — `post_form_dialog.dart`, `board_form_dialog.dart`, `posts_view_screen.dart` leak English in the primary zh-Hant create path | UX (reads as bugs, quick win) | P1, quick win |
| 5 | **Onboarding benefit-framing + guided first session** — lead with outcome not mechanism; surface Discover; first-three-actions guidance | UX | **✅ done 2026-07-03** (benefit-led onboarding lede per 行銷策略書; empty timeline = three-step guided start) |
| 6 | **Trust-gated upgrade CTA dead-end** — gate the「升級驗證」CTA on a configured issuer or add an interim「即將開放」state while TW-provider is fail-closed | UX | **✅ done 2026-07-03** (issuer /readyz probe → disabled 即將開放 state) |
| 7 | Privacy-preserving metrics baseline folded into the above so launch teaches something | PM (+ Phase 0 observability) | **✅ done 2026-07-03** — aggregate-only ProductPulse gauges on relay /metrics ([spec](superpowers/specs/2026-07-03-constitutional-measurement-design.md)) |

Items 1, 2, 5, 6 are new/sharpened; they extend the Add/Improve tables
below. Item 4 is a tracked quick-win bug-fix batch. Items 3 and 7 are
already underway (architecture Phase 1 / Phase 0).

### Add（新增）

| Item | Priority | Plan | Why |
|---|---|---|---|
| Notification system — in-app feed + badge first, content-free push second | P1 — **✅ shipped**; APNS token provider landed 2026-07-03 (native, no Firebase) — only APNS/FCM **credentials** remain (env config) | [Plan](superpowers/plans/2026-06-12-notification-system.md) | Local projection over already-synced data (replies/follows/messages/moderation outcomes), feed + bell badge + settings; relay wake scheduler is debounced and strictly content-free (`{"hint":"sync"}`) |
| Content reporting + board moderation tools | P1 — **✅ shipped 2026-06-13** (incl. app tombstone/lock rendering) | [Plan](superpowers/plans/2026-06-12-content-reporting-moderation.md) | Reason-coded reports on both rails with tier-aware rate limits, web moderator console (queue/actions/audit), host-scoped tombstones + thread locks enforced at both write chokepoints and rendered web + app |
| Trust-gated boards（真人驗證版）| P1 — **✅ shipped 2026-06-13** | [Plan](superpowers/plans/2026-06-12-trust-gated-boards.md) | Highest ROI in the repo: the whole VC→tier pipeline existed, boards already had an empty `posting_policy` field — `min_post_tier` is now enforced relay-side and surfaced in app + web frontend |
| Cold-start strategy — genesis boards, default follows/subscriptions, seed content | P2 — **✅ engineering 2026-07-03** | [Ops runbook](operations/cold-start-seeding.md) | Seeding tool + first-run auto-subscriptions + guided first session shipped; founding posters/cadence is the remaining (ops) work |
| Sharing & deep links — OG tags on frontend, share sheet + universal links in app | P2 — **✅ done 2026-06-13** | — | Frontend injects og/twitter/canonical tags on board/thread pages (SSR over the SPA); app has share buttons (share_plus) + in-app deep-link routing (`trisaura://content/...` + https). Remaining: OS universal-link association files (apple-app-site-association / assetlinks.json) and a relay per-thread endpoint for richer thread previews |
| Privacy-preserving product metrics (activation/retention, constitution-compatible) | P2 — **✅ done 2026-07-03** | [Spec](superpowers/specs/2026-07-03-constitutional-measurement-design.md) | Aggregate-only ProductPulse (registered/active/new/returning authors, active boards) on relay /metrics; no client telemetry, no per-user output |

### Remove / Freeze（刪除或凍結）

| Item | Decision |
|---|---|
| Extra app locales (de/es/fr/ja/ko/pt) | **✅ Cut to zh-Hant + en 2026-06-17** — removed the unused ARB locales (~3.3k LOC); the UI is authored with `uiCopy(zh:, en:)`. Re-add with real international users |
| Messenger expansion | **Contain**: 1:1 MVP stays, but no further scope (groups/media/read-receipts) — E2E messaging is a separate product and not this one's wedge |

> **AT Protocol / `did:plc` is no longer "frozen"** — it moved out of this
> section on 2026-06-16. `did:elix` is the canonical identity; `did:plc` is now a
> defined **opt-in Bluesky bridge** (its stub creation path was retired and the
> real DAG-CBOR genesis is Phase D). Tracked in the **Next** track below and the
> [layered identity plan](superpowers/plans/2026-06-16-layered-identity-did-method-plan.md).

### Improve（改善）

最新檢查：[2026-09-13 產品功能設計複查（1.0.12）](reviews/2026-09-13-elix-product-design-review.md)。
PD1–PD8 已完成本機實作，包括原文入口、傳送中心、草稿、匿名閱讀、信任標示、搜尋範圍、復原導引及 Relay 社群查詢。詳見 [實作及驗證紀錄](reviews/2026-09-14-product-flow-implementation.md)；後端已部署，1.0.13 已上傳 TestFlight；後續已由 V3 架構接棒。

| Item | Notes |
|---|---|
| Value-prop copy: mechanism → benefit | Onboarding/marketing says「先建立身分」(engineer-speak); users need outcomes:「沒有機器人的討論區」「帳號和內容永遠是你的」 |
| Post-registration empty state | First session should guide: subscribe genesis boards, follow suggestions, first murmur — client half of the cold-start item |

## Now（進行中）

| Item | Priority | Links | Notes / dependencies |
|---|---|---|---|
| iOS staging release hardening — real Rust FFI bridge, relay auto-seed, DID auto-anchor, `elix.cool` rebrand, CI strict analyze | P1 | (no plan file; see recent `main` commits) | Current active work stream; consider capturing remaining iOS/TestFlight steps in a plan like the Android checklist |
| **Identity recovery & re-anchor** — multi-device attestation, encrypted identity-key backup, relay re-anchor protocol, anchor as user-signed portable object | P1 — launch blocker · **core flow ✅ done 2026-06-13 (device-loss recovery works end-to-end)** | [Design](superpowers/plans/2026-06-13-identity-recovery-reanchor-design.md) · [Architecture plan — Phase 1](architecture/service_architecture_plan.md) | Shipped: anchor object + chain + encrypted backup (foundation); relay re-anchor endpoints + device-attestation verification + recovery 72h grace/alert/veto, did_accounts as cache; **app device keys + recovery wizard (restore-from-backup → rotation re-anchor)** with a passing device-loss walkthrough test against an in-process relay doing the real verifications. **Remaining (not launch-blocking):** move anchor crypto to rust; a real two-device manual walkthrough (needs hardware). ~~QR approve-from-other-device~~ (✅ 2026-07-03: new-device QR request + old-device scanner, device-key recovery_proof, anti-replay chain check), ~~publishInitialAnchor onboarding wiring~~ (already shipped), ~~veto alert UI~~ (✅ 2026-07-03) |
| Custody-class labeling + rust `zeroize` (reduced-trust mode made explicit) | P1 | [Architecture plan — Phase 1](architecture/service_architecture_plan.md) · [Compliance review](superpowers/specs/2026-05-24-engineering-constitution-compliance-review.md) | G1 closes via Base Rule 1's explicit reduced-trust branch: software custody, plainly labeled; fix comments that overclaim enclave custody. **Hardware custody itself deferred to Later** (product decision 2026-06-13 — user barrier too high; returns as opt-in per-device upgrade, zero protocol change) |
| Cross-cutting foundations — app↔relay API versioning + observability baseline | P1 — **✅ done 2026-06-13** | [Architecture plan — Phase 0](architecture/service_architecture_plan.md) | Versioning: `x-ansible-protocol` header + `/api/v1/meta` + `426 upgrade_required` on relay & appview, op `schema_version` (additive, out of signed payload). Observability: `GET /metrics` (Prometheus) on relay/appview/issuer/frontend with the series later phases need for exit criteria (sig pass/fail, op growth, ingest lag, wake sends). Phase 0 complete |

## Next（下一步）

### ~~原生 App 社群資料通訊統一走 Relay（2026-09-14）~~（已由 V3 單一核心服務取代 — 2026-12-09）

> **Superseded by V3 (2026-12-09):** V3 已將 Write & Auth Plane 與 Read Plane 整併為單一 **Elix Core API**（0ms 同進程投影），Web 與原生 App 統一以 Stateless Thin Client 呼叫單一 API Base URL，不再維護獨立 AppView 服務。以下歷史紀錄保留備查。

- [x] 原生社群 feed、公開檔案、探索、搜尋、互動及脈絡內容改讀所選 Relay。
- [x] Relay 提供自有公開查詢及分頁，不轉送 AppView，也不下載全站 delta 作前端搜尋。
- [x] 1.0.13 (2026091401) 已上傳 TestFlight，[發布紀錄](reviews/2026-09-14-elix-1.0.13-release.md)。

| Item | Priority | Links | Notes / dependencies |
|---|---|---|---|
| TW provider **production** adapter (real TW FidO/MOICA partner API) | P1 | [Plan](superpowers/plans/2026-05-05-tw-provider-production-integration.md) · [Adapter boundary plan](superpowers/plans/2026-05-05-issuer-production-adapter-boundary.md) | Production-shaped flow + fail-closed boundary are done; the real partner integration is blocked on external partner API / trust-anchor details |
| MobileMoica RP production configuration | P1 | [Plan](superpowers/plans/2026-05-30-mobilemoica-rp-explicit-disclosure.md) · [Spec](superpowers/specs/2026-05-30-mobilemoica-rp-explicit-disclosure-design.md) | Flow implemented; production stays fail-closed until approval artifact IDs, MobileMoica service credentials, trust anchors, PKCS#7 validation, and revocation checks are configured |
| Android release readiness (beta build → Play Store) | P2 | [Plan](superpowers/plans/2026-05-10-android-release-readiness-checklist.md) | **Rust core now ships in the APK (2026-07-03)** — cargokit wired into the DID plugin's Android gradle; debug APK builds with libansible_rust_core.so for arm64/armv7/x86_64. Remaining: on-device platform verification, signing keys + Play listing (user-held) |
| External host compliance level — local persistence + policy use | P2 — **✅ done 2026-07-03** | [Compliance review](superpowers/specs/2026-05-24-engineering-constitution-compliance-review.md) | RemoteNode persists the host-declared level (drift v26, captured at add/seed time); consumed in default-subscription ranking + displayed on saved hosts (display/ranking only, never trust-bearing) |
| Data-plane integrity — AppView independent signature re-verification, relay signed snapshots + retention, relay schema separation | P2 — **verification ✅ + snapshots/retention ✅ done 2026-06-13**; ops partitioning + schema separation deferred | [Architecture plan — Phase 2](architecture/service_architecture_plan.md) | AppView now independently Ed25519-verifies every fold and excludes unverified rows from public reads; relay serves content-addressed signed snapshots (`/api/v1/ops/snapshot`) + guarded retention so consumers rebuild from snapshot+delta. Remaining: physical `ops` partitioning (risky live migration) + identity/forum/federation schema separation |
| **Canonical identity method (`did:elix`) & trust** — `did:elix` canonical + `did:key` wallet holder + opt-in `did:plc` bridge + Issuer Trust Registry + cross-relay resolution v0 | P1 — **Phases A + B + C ✅ done + tested 2026-06-16/17, deployed**; only `did:plc` bridge (D) remaining | [Layered identity plan](superpowers/plans/2026-06-16-layered-identity-did-method-plan.md) · [Architecture plan — Phase 1.5](architecture/service_architecture_plan.md) | Shipped: `did:elix` derivation + `did:key` encoder (cross-verified vs rust), `also_known_as` on anchors, relay DID-document resolution, **app registration mints `did:elix`** (+ `main.dart` canonical persistence), Issuer Trust Registry (`untrusted_issuer` + per-type gating), cross-relay `FederatedResolver` with self-certifying peer verification (relay + app, lying-peer rejection proven). Remaining: the real DAG-CBOR `did:plc` Bluesky bridge (Phase D). Global directory governance + atproto content interop are separate follow-up specs |

### Shipped since 2026-06-16 (summary)

- **Forum hosting completion sweep (2026-07-07)** — relay signed-intent board
  *update* endpoint (`POST /api/v1/forum-host/boards/:id/update`,
  creator-only, replay-protected, fail-closed) + app「我主持的看板」hosted-board
  admin screen; composer posting-gate pre-check banner; cross-post target
  selector (「同時發佈到…」) with per-target failure feedback; host
  constitution-compliance warning on add (display-only, never trust-bearing);
  report-flow test seams + payload-verifying tests.
- **Legal / store-readiness pages (2026-07-07)** — server-rendered bilingual
  `/privacy`, `/terms`, `/about`, `/account-deletion` on the distribution
  frontend (no-JS, store-reviewer-safe); app About screen (version + legal
  links via `ANSIBLE_FORUM_WEB_BASE_URL`); store questionnaire answers in
  [store_listing_privacy.md](deployment/store_listing_privacy.md).
- **GCP production prep (2026-07-07)** — dev ZKP verification-key placeholders
  no longer bake into prod (runtime.exs forces an empty registry unless
  `ANSIBLE_RELAY_ZKP_VERIFICATION_KEYS` supplies audited keys; dev-proof flag
  hard-asserted false); `scripts/gcp/` idempotent provision/deploy/preflight;
  [Postgres backup & PITR runbook](deployment/postgres_backup_pitr.md);
  [go-live checklist](deployment/gcp_production_checklist.md).

- **Elix Threads-style redesign complete** — all 9 design screens implemented
  (feed/detail/board/thread earlier; onboarding/compose/notifications/settings
  polish 2026-07-02), design vendored, screenshot harness verified.
- **Murmur/note comments** — distinct `comment` entity end-to-end (app,
  relay, appview `GET /api/v1/thread/:id`); **deploy gate**: relay-dev +
  appview-dev redeploys still pending.
- **Sharing loop closed** — universal-link association files + relay thread
  preview → frontend OG (2026-07-03).
- **Push end-to-end on iOS** — native APNS token provider; only credentials
  remain (2026-07-03).
- **Hijack-resistance veto UI** — pending-recovery alert + one-tap veto
  (2026-07-03).
- **Portable issuer re-verification** — relay persists+serves the accepted
  issuer-signed VC; the app re-verifies the issuer proof itself; tiers never
  trusted from a relay again (2026-07-03; closes the federation trust hole).
- **prod-readiness branch** — appview SSRF guard/ingest resilience, FFI panic
  recovery, frontend origin pinning (parallel work stream, 2026-07-03).

### Deferred by decision（明確延後 — 決策記錄）

| Item | Decision | Revisit when |
|---|---|---|
| Hardware key custody (Secure Enclave / StrongBox) | Product decision 2026-06-13: user barrier too high for launch; `custody_class` labeling is the honest interim | As an opt-in per-device upgrade post-launch (zero protocol change) |
| Standalone Reputation Labeler service | Decision D3: extract only when a second consumer exists; tier paths already propagate end-to-end | A second consumer (external AppView / other relay) appears |
| Push distribution firehose (Phase 3) | Gated on Phase 2 ops partitioning (restart-safety); polling ingest is correct at current scale | Ingest lag or wake latency SLOs are missed |
| Physical `ops` partitioning + schema separation | Risky live migration; deferred with Phase 2 sign-off | Op table growth approaches operational limits |
| Android release (signing / Play listing) | Blocked on user-held signing keys + Play account; engineering checklist exists | Owner allocates the release window |
| LLM plugin / MCP agent access | **Local MCP path ✅ 2026-07-14** (`ansible_mcp` read-only stdio server + in-app consent); remote/cloud path still backlog, should ride app-mediated web-session grants | Remote path: after launch stabilizes |
| Multi-AppView / multi-region scale-out | P4 by design; single AppView is a reproducible projection | Genesis-region capacity or latency demands it |

## Later（未來）

| Item | Priority | Links | Notes / dependencies |
|---|---|---|---|
| Hardware key custody (Secure Enclave / StrongBox) as an **opt-in per-device upgrade** | P3 — deferred 2026-06-13 | [Phase 1.0 design §D1](superpowers/plans/2026-06-13-identity-recovery-reanchor-design.md) | Product decision: user barrier too high for launch. The anchor's `custody_class` + device-record flow is the ready mount point — dual-key P-256 attestation slots in with zero protocol change; ES256 identity-key migration permanently rejected |
| Push distribution — op firehose over Phoenix Channels, Oban delivery workers, abuse-detection completion | P3 | [Architecture plan — Phase 3](architecture/service_architecture_plan.md) | After Phase 2 (snapshots make push restart-safe); replaces AppView polling and the Postgres retry loop |
| Federation completion — Nostr key custody, full ActivityPub inbox behaviors | P3 — **AP inbox core ✅ 2026-07-03** (Follow → record + Accept via delivery queue, Undo Follow; edges mirror-cosmetic, never trust-bearing) | [Architecture plan — Phase 4](architecture/service_architecture_plan.md) | Remaining: inbound HTTP-signature verification (upgrades inbox to authenticated) + Nostr production key custody |
| DNS handle verification (DNS TXT + HTTPS `/.well-known`) | P3 — **✅ done 2026-07-03** | [Architecture plan — Phase 4.3](architecture/service_architecture_plan.md) | atproto-compatible: TXT `_atproto.<handle>` or `/.well-known/atproto-did`, served at `GET /api/v1/identity/verify-handle` (rate-limited, resolver-injected tests) |
| Standalone Reputation Labeler service | P3 | [Architecture plan — Phase 4.4](architecture/service_architecture_plan.md) | Extract only when a second consumer exists (decision D3); VP→tier paths already propagate relay → AppView → app badges |
| LLM plugin / MCP agent access (ChatGPT, Claude, Codex, local MCP) | P3 — **local MCP (Phase 3) ✅ 2026-07-14** | [TODO](superpowers/todos/2026-05-16-llm-plugin-mcp-access.md) · [spec](superpowers/specs/2026-07-14-local-mcp-agent-access-design.md) · [plan](superpowers/plans/2026-07-14-local-mcp-agent-access.md) | `ansible_mcp` read-only stdio server, grant-gated via Settings → Local AI Access, desktop only. Remote/cloud path still backlog; should reuse app-mediated web-session grants; never exposes root DID keys |
| AI Agent (Component F) — summarisation/filtering over firehose | P4 | README component table | Explicitly P4; local AI-assistance foundation (providers, context packs, review flows) already landed via content lineage work |
| Multi-AppView federation / multi-region scale-out | P4 | [Architecture plan — Phase 5](architecture/service_architecture_plan.md) · [AppView design](superpowers/specs/2026-06-04-scalable-following-feed-appview-design.md) | Single AppView is a reproducible projection today; multi-region (genesis target), cross-region transport (decision D2), and CDN/WAF land here |

## Parked（暫停）

| Item | Links | Why parked |
|---|---|---|
| zkID / OpenAC MOICA forum personhood path | [Plan](superpowers/plans/2026-05-30-zkid-moica-forum-personhood.md) | Explicitly **paused** in favor of the MobileMoica RP path; resume only if a true zkID/Mopro TW FidO binding becomes available with raw artifacts kept inside the local proving boundary |

## Done（已完成）

Ordered roughly by plan date. "Done" = MVP scope of the plan landed on `main`
(verified against commit history); partial/legacy caveats live in the README
component status table.

| Plan | Spec | Notes |
|---|---|---|
| [Follow users & boards](superpowers/plans/2026-05-04-follow-users-boards.md) | [design](superpowers/specs/2026-05-04-follow-users-boards-design.md) | Follow store, domain service, projector, inbox routing, UI (checklist not ticked; commits landed 05-04/05) |
| [TW digital identity VC wallet](superpowers/plans/2026-05-04-tw-digital-identity-vc-wallet.md) | — | Wallet foundation, Go issuer, VP verifier, presentation UI ("complete VC wallet Tasks 3-5" landed; mock provider later replaced) |
| [Issuer production adapter boundary](superpowers/plans/2026-05-05-issuer-production-adapter-boundary.md) | [design](superpowers/specs/2026-05-05-issuer-production-adapter-boundary-design.md) | Fail-closed without TW production adapter |
| [Shared credential wizard](superpowers/plans/2026-05-05-shared-credential-wizard.md) | [design](superpowers/specs/2026-05-05-shared-credential-wizard-design.md) | Multi-flow wizard embedded in Wallet |
| [TW provider app UX](superpowers/plans/2026-05-05-tw-provider-app-ux.md) | [design](superpowers/specs/2026-05-05-tw-provider-app-ux-design.md) | Wallet-first start/authorize/poll/issue flow |
| [TW provider production integration](superpowers/plans/2026-05-05-tw-provider-production-integration.md) | — | Stateful start/callback/status/issue API, replay rejection, no raw-assertion storage. Real partner adapter → see **Next** |
| [Content lineage, transformation & AI assistance](superpowers/plans/2026-05-06-content-lineage-transformation-ai.md) | [design](superpowers/specs/2026-05-06-content-lineage-transformation-design.md) · [TODO](superpowers/todos/2026-05-06-content-lineage-transformation-ai.md) | All TODO phases checked: murmur/note/discussion lineage, AI providers, review flows, public Lexicon sync |
| [TW provider operational hardening](superpowers/plans/2026-05-06-tw-provider-operational-hardening.md) | [design](superpowers/specs/2026-05-06-tw-provider-operational-hardening-design.md) | Session cleanup, audit-safe counters, health/readiness, deployment doc |
| [Federation implementation](superpowers/plans/2026-05-09-federation-implementation.md) | [strategy](superpowers/specs/2026-05-09-federation-strategy-design.md) | Publication outbox, app-side Nostr adapter, relay-side ActivityPub projection (80/81 boxes checked). Adapters remain "partial" per README |
| [Forum Host board model](superpowers/plans/2026-05-10-forum-host-board-implementation.md) | [design](superpowers/specs/2026-05-10-forum-host-board-design.md) | Forum-Host-owned hosted boards; UI copy superseded by 06-02 boundary work (see plan's alignment note) |
| [Mobile backup storage policy](superpowers/plans/2026-05-10-mobile-backup-storage-policy.md) | — | Backup-eligible canonical data vs no-backup remote mirror cache, iOS + Android |
| [App-mediated web session](superpowers/plans/2026-05-11-app-mediated-web-session.md) | [design](superpowers/specs/2026-05-11-app-mediated-web-session-design.md) · [TODO](superpowers/todos/2026-05-11-app-mediated-web-session.md) | All phases checked; bearer-token path superseded by httpOnly cookie hardening from boundary work |
| [Forum frontend IA / visual](superpowers/plans/2026-05-11-forum-frontend-ia-visual-implementation.md) | [design](superpowers/specs/2026-05-11-forum-frontend-ia-visual-design.md) · [web dev design](superpowers/specs/2026-05-11-web-development-design.md) | Renderers, app shell, Elix design system, frontend tests (checklist not ticked; commits landed) |
| [Encrypted messenger protocol](superpowers/plans/2026-05-14-encrypted-messenger-protocol.md) | [design](superpowers/specs/2026-05-14-encrypted-messenger-protocol-design.md) | 1:1 E2E messenger: Rust crypto facade, mailbox API, Postgres relay store, UI (checklist not ticked; commits landed) |
| [Messenger contact discovery](superpowers/plans/2026-05-14-messenger-contact-discovery.md) | [design](superpowers/specs/2026-05-14-messenger-contact-discovery-design.md) | Contact store, resolvers, availability endpoint, picker, requests/ID compose |
| [Passport wallet credential extension](superpowers/plans/2026-05-24-passport-wallet-credential-extension.md) | [design](superpowers/specs/2026-05-24-passport-wallet-credential-extension-design.md) | Passport NFC personhood, unified bindings, Data Integrity proofs, OID4VP QR presentation |
| [MobileMoica RP explicit disclosure](superpowers/plans/2026-05-30-mobilemoica-rp-explicit-disclosure.md) | [design](superpowers/specs/2026-05-30-mobilemoica-rp-explicit-disclosure-design.md) | Flow + broker boundary implemented; production config → see **Next** |
| [Relay / Forum Host boundary](superpowers/plans/2026-06-02-relay-forum-host-boundary-implementation.md) | [design](superpowers/specs/2026-06-02-relay-forum-host-boundary-design.md) | Durable forum host store, signed intents, discovery endpoints, cookie web sessions, compliance metadata (checklist not ticked; ~40 commits landed) |
| [Following feed — followed-author sync](superpowers/plans/2026-06-04-following-feed-author-sync.md) | [AppView design](superpowers/specs/2026-06-04-scalable-following-feed-appview-design.md) | Followed-author op retention gate, unfollow purge |
| [Following feed — murmur/note timeline](superpowers/plans/2026-06-04-following-feed-murmur-note.md) | same as above | Public murmur/note as relay ops + timeline projector |
| [AppView Component D — Phase B](superpowers/plans/2026-06-05-appview-component-d-phase-b.md) | same as above | `ansible_appview/phoenix` ingest + timeline; **Phase C** (fan-out-on-write home timeline, follow-graph index, Redis) and discovery P1–P3 also landed |

Spec-only items that landed without a separate plan: the
[engineering constitution](superpowers/specs/2026-05-24-tris-aura-engineering-constitution-design.md)
and the [full architecture diagram](superpowers/specs/2026-05-31-full-architecture-diagram-design.md).

## Known gaps & compliance debt（已知缺口）

Source: [constitution compliance review (2026-05-24)](superpowers/specs/2026-05-24-engineering-constitution-compliance-review.md)
and the README component status table.

1. **Key custody + reduced-trust mode** — *resolution path changed
   2026-06-13.* Raw private key hex still persists via secure-storage-style
   APIs and some comments overclaim Secure Enclave/StrongBox semantics, but
   per product decision hardware custody is **deferred** (user barrier too
   high): compliance now closes via Base Rule 1's explicit reduced-trust
   branch — software custody with `custody_class` labeling + the recovery
   design ([Phase 1.0 design](superpowers/plans/2026-06-13-identity-recovery-reanchor-design.md)),
   no silent overclaiming. Hardware returns later as an opt-in per-device
   upgrade. Affects DID, PLC, and Nostr key paths.
2. **External host compliance level** — **✅ resolved 2026-07-03.** Local
   `RemoteNode` records persist the host-declared level; default-subscription
   ranking consumes it and saved hosts display it (display/ranking input
   only — trust still comes exclusively from issuer-signed attestations).
3. **TW provider production adapter** — issuer fails closed in production by
   design until the real partner API / trust anchors are configured (same gap
   gates MobileMoica RP production).
4. **Standalone Reputation Labeler** — tier mapping exists inside the relay
   path only; no independent labeler service.
5. **DNS handle verification** — **✅ shipped 2026-07-03** (relay endpoint; wiring custom-domain handles into registration remains future product work).
6. **AI Agent (Component F)** — not started (P4).
7. **Partial adapters** — Nostr production key custody incomplete; ActivityPub
   inbox core behaviors (Follow/Accept/Undo) landed 2026-07-03 but inbound
   HTTP-signature verification remains (edges are mirror-cosmetic until then). The `did:plc` *creation* path was
   retired (canonical identity is `did:elix`); the real DAG-CBOR `did:plc`
   genesis is the opt-in Bluesky bridge, Phase D (see README component table).
8. Items the review **fixed** (Email OTP ≠ verified human; wallet parser
   rejects passport/personhood claims; mock provider no raw-assertion
   fallback) and **cleared as compliant** (passport binding, publication
   fail-closed, TW raw-data retention specs) are recorded in the review doc.

## How planning works here（規劃流程）

- **Specs** live in `docs/superpowers/specs/` — design documents
  (`YYYY-MM-DD-*-design.md`) plus the
  [engineering constitution](superpowers/specs/2026-05-24-tris-aura-engineering-constitution-design.md)
  and its [compliance review](superpowers/specs/2026-05-24-engineering-constitution-compliance-review.md).
- **Plans** live in `docs/superpowers/plans/` — task-by-task implementation
  plans with `- [ ]` checklists. Caveat: checklists are not always ticked when
  work lands, so cross-check git history before trusting an unchecked plan.
- **Constitution gate** (see [AGENTS.md](../AGENTS.md)): before any spec, plan,
  or implementation touching identity, storage, sync, verification,
  federation, moderation, ranking, governance, credentials, Wallet, Issuer,
  Relay, Forum Host, or AppView, read the constitution first; specs/plans must
  include a `Constitution Review` section (or state why it does not apply),
  and check the compliance review before claiming compliance.
- **TODOs / parked backlog** live in `docs/superpowers/todos/` — currently the
  two completed phase checklists linked above plus the parked
  [LLM plugin & MCP access](superpowers/todos/2026-05-16-llm-plugin-mcp-access.md) backlog.
