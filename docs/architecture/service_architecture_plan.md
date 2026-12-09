# Service Architecture Plan v1.0 (Superseded by V3)

> **Status: Superseded (2026-12-09)** — Replaced by
> **[docs/ARCHITECTURE_AND_ROADMAP_V3.md](../ARCHITECTURE_AND_ROADMAP_V3.md)**
> (Pragmatic Low-Friction Architecture) under
> **[Engineering Constitution V2.0](../superpowers/specs/2026-05-24-tris-aura-engineering-constitution-design.md)**.
>
> **What changed in V3:** Clients move from local-first Drift/SQLite sync +
> client-side signing to stateless Thin Clients (Web SSR/SPA + lightweight
> Native App) reading directly from AppView (Read Plane) and writing JSON API
> requests to Relay (Write & Auth, `hosted_custody` server-signed `did:elix`),
> gated by P0 `ClientIntegrityVerifier` (App Attest / Play Integrity /
> Turnstile) and an isolated Verification & Nullifier Service (`Lv.0`/`Lv.1`/
> `Lv.2`). Multi-relay/federation and self-custody key export move to **Later**
> (post-PMF).
>
> The original v1.0 document below (dated 2026-06-12) is preserved as
> historical reference for existing backend modules and Passport NFC verifier
> boundaries.

---

> Original Status: Active plan (V2 era)
> Date: 2026-06-12
> Scope: relay, appview, issuer, distribution frontend, app sync/identity
> boundary — how the current MVP services evolve into the launch and
> at-scale architecture.
>
> This is the architecture-level companion to [docs/ROADMAP.md](../ROADMAP.md)
> (feature planning). It consolidates the gaps scattered across the
> [compliance review](../superpowers/specs/2026-05-24-engineering-constitution-compliance-review.md),
> [SOSP](../security/sosp.md) component TODOs,
> [scaling operations](../deployment/scaling_operations.md) follow-ups,
> [genesis hosting](genesis_hosting.md) targets, and the
> [federation strategy](../protocol/tris_aura_federation_strategy_v0.1.md)
> into one sequenced plan.

## Constitution Review

Per [AGENTS.md](../../AGENTS.md), this plan touches identity, storage, sync,
federation, and ranking. Checklist answers:

1. **Identity/credentials involved:** app-held DID signing keys, Nostr keys,
   VC trust anchors. Phase 1 gives them a recovery path and explicit
   custody-class labeling (Base Rule 1's reduced-trust branch); hardware
   custody is deferred to an opt-in upgrade — identity autonomy is
   strengthened either way, never weakened.
2. **Data leaving the device:** no new paths. Phases 2–3 change *how* already
   chosen distribution paths are stored/delivered (partitioning, push), never
   *what* is distributed. Private content remains fail-closed (Base Rule 2).
3. **Minimum claim:** unchanged; Phase 2 ingest verification re-checks
   signatures, it does not add identity claims.
4. **Raw legal identity:** unaffected; no phase introduces raw identity into
   relay payloads, logs, or federation payloads.
5. **Trust/ranking changes:** Phase 1 makes external-host compliance level a
   policy input — reason-coded per Base Rules 4/7.
6. **Personhood bindings:** unchanged (issuer boundary stays as reviewed).
7. **Exit/rotation:** Phase 1.0 makes this explicit — recovery, re-anchor, and
   anchor portability are designed *before* hardware custody lands, so the
   custody upgrade never removes the user's exit or recovery path; reduced-
   trust mode preserves a lower-trust option throughout.
8. **External hosts:** compliance level becomes persisted and policy-readable
   (closing the review's second remaining gap).

## 1. Current State（現況）

```
┌─ Device boundary ─────────────────────────────┐
│ Flutter app (ansible_node/app)                │
│  ├─ Drift SQLite (canonical local content)    │
│  ├─ Rust FFI (Ed25519, MST, Lexicon signing)  │
│  └─ keys: raw hex in flutter_secure_storage ⚠ │
└──────┬──────────────┬─────────────────────────┘
       │ XRPC/REST    │ Nostr (client→relay, direct)
       ▼              ▼
┌─ Relay / Forum Host (Phoenix, :4001) ─────────┐     ┌─ Nostr relays ─┐
│  DID anchor · op store (append-only, ⚠ growth)│     └────────────────┘
│  forum host · web sessions · ActivityPub MVP  │
│  discovery · reputation mapping               │
└──────┬──────────────────────┬─────────────────┘
       │ op-delta HTTP poll ⚠ │ AP federation (retry in Postgres ⚠)
       ▼                      ▼
┌─ AppView (Phoenix, :4003) ──┐    ┌─ Fediverse ─┐
│  PG projection · timelines  │    └─────────────┘
│  follow graph · discovery   │
│  ingest trusts relay sig ⚠  │
└─────────────────────────────┘
┌─ Issuer (Go, :4002) ────────┐  ┌─ Frontend (Node, :5173) ──┐
│  W3C VC · did:web · TW/     │  │  Forum Host public views  │
│  MobileMoica · Passport NFC │  │  app-approved web sessions│
└─────────────┬───────────────┘  └───────────────────────────┘
              │ private Cloud Run request (OIDC ID token)
              ▼
┌─ ZKPassport Verifier (Node, :8080) ─────────────────────────┐
│ pinned ZKPassport proof/public-input checks · no VC issuance │
│ Passport NFC Beta                                             │
└──────────────────────────────────────────────────────────────┘
```

⚠ = known architectural debt addressed by this plan.

Identity is protocol-neutral per the federation strategy, with a single
canonical method: the user identity is `did:elix` (Phase 1.5), `did:key` is
the wallet-holder role of the same root key, and AT Protocol/`did:plc` is an
**opt-in** Bluesky alias (not the canonical and not required). Nostr and
ActivityPub are first-class projection adapters; the app signs intents, the
relay distributes.

## 2. Gap Inventory（缺口清單）

| # | Gap | Source | Severity |
|---|---|---|---|
| G1 | Raw private key hex in secure storage; no hardware custody, no reduced-trust mode | Compliance review | **Launch blocker** — closes via explicit custody-class labeling (Phase 1); hardware custody itself deferred to Later (opt-in upgrade, product decision 2026-06-13) |
| G2 | External-host compliance level not persisted locally, not consumed by ranking/sync/trust | Compliance review | **Launch blocker** |
| G3 | No `zeroize`/`secrecy` in `ansible_rust_core` (key material lingers in memory) | SOSP A-1 | High |
| G4 | AppView ingest trusts relay's signature check; no independent re-verification, signed payloads not retained | SOSP D-1, scaling §5 | High |
| G5 | Relay `ops` table unbounded; no partitioning, snapshots, or retention | Scaling §1 | High |
| G6 | Client + AppView pull by polling (thundering herd at scale) | Scaling §2, genesis C-3 | Medium |
| G7 | ActivityPub/messenger delivery fan-out backed by Postgres retry loop (no backpressure, no dead-letter) | Scaling §3 | Medium |
| G8 | Peer-level token bucket + security metrics missing in abuse detection | SOSP C-1 | Medium |
| G9 | Nostr production key custody incomplete | README, federation strategy | Medium |
| G10 | ActivityPub federation behaviors incomplete (full inbox handling, Undo/Reject paths) | README | Medium |
| G11 | DNS handle verification not started | README | Low |
| G12 | Standalone reputation labeler (tier mapping lives inside relay) | README | Low |
| G13 | Multi-region / multi-AppView (genesis target) | genesis_hosting.md | Later |
| G14 | No identity recovery path — single-device raw keys already make device loss = permanent identity loss; constitution requires migration/recovery without operator authority | Base Rule 1; this review | **Launch blocker** — design written 2026-06-13 |
| G15 | Relay is the de facto identity authority: anchors are relay DB rows, not user-signed portable objects; identity/forum/federation data not schema-separated | Base Rule 1; this review | High |
| G16 | No app↔relay API versioning/negotiation — op format evolution (Phase 2) will break long-tail clients | This review | High |
| G17 | No observability baseline — phase exit criteria (signature rejection rate, op growth, ingest lag) have no metrics to stand on | SOSP C-1 (partial); this review | High |
| G18 | Canonical user DID is the `did:plc` **local stub** — domain/relay-coupled and not independently resolvable; no portable method and **no cross-relay resolution** (a third party can't resolve a user hosted on another relay). Wrong shape for an open, multi-operator federation | [Layered identity plan](../superpowers/plans/2026-06-16-layered-identity-did-method-plan.md); Base Rule 1 | High |
| G19 | No Issuer Trust Registry — "anyone can run an issuer" means a valid issuer signature is not enough; verifiers have no governed accept/reject list | [Layered identity plan](../superpowers/plans/2026-06-16-layered-identity-did-method-plan.md) | Medium |
| G20 | Passport verifier Cloud Run IAM is inconsistent: Cloud Build enables invoker checking, but generic `deploy.sh verifier` still permits unauthenticated invocation | [Embedded ZKPassport design](../superpowers/specs/2026-07-23-embedded-zkpassport-issuance-design.md) | **Passport production blocker** |

## 3. Target Architecture（目標架構）

At **launch**: same five services, with (a) hardware-held or explicitly
reduced-trust keys on device **plus a working recovery path**, (b) every
public fold independently signature-verified, (c) bounded relay storage with
signed snapshots, (d) compliance level as a first-class policy input across
ranking/sync/trust, (e) DID anchors as user-signed, self-certifying objects
that can be re-presented to a different relay — the relay stores and serves
anchors but is not the sole authority over identity continuity.

At **scale**: push-based op distribution (WebSocket firehose with jittered
backoff), queue-backed delivery workers, partitioned op storage with archived
snapshots, CDN-fronted frontend, and the genesis multi-region topology — all
without changing the trust model established at launch.

Deliberate non-goals (unchanged from the federation strategy): the app never
implements ActivityPub server endpoints; Nostr/AP stay projections, never the
canonical store; GCP Pub/Sub is **not** required for single-region scale —
Phoenix PubSub + WebSocket replaces the genesis C-3 Pub/Sub assumption until
multi-region demands otherwise (decision D2 below).

### Passport NFC verification boundary (Beta)

Passport NFC is an optional high-assurance Wallet upgrade, not an
account-creation requirement. The phone reads and proves passport data locally.
It sends the Issuer a ZK proof envelope and minimum ceremony binding
(`holder_did`, single-use challenge values, requested nationality, circuit
version, and verification-key identity), never MRZ, DG data, document number,
legal name, face image, BAC/PACE material, or raw chip data.

The Go Issuer owns challenge creation/consumption, duplicate-binding policy,
VC issuance, and durable issuer-side state. It delegates only cryptographic
proof and public-input verification to the separately deployed Node
`ansible_zkpassport_verifier`. The verifier returns only validity, verified
nationality, age predicate, and issuer-scoped binding input; it cannot issue a
credential. The Issuer stores duplicate-prevention commitments only inside its
boundary and never puts them in VCs, VPs, Relay, AppView, logs, or federation
payloads. This is separate from the retired Relay Phase-1 Groth16 anchor flow
and its `ZkpVerificationKeys` registry; that legacy registry is not a Passport
NFC verifier.

```text
Wallet (local NFC + proving)
  -- minimal proof envelope + holder/challenge binding --> Issuer
  -- Cloud Run OIDC ID token; IAM invoker = Issuer SA --> ZKPassport Verifier
  <-- validity + minimum disclosed predicates / scoped binding --
  <-- separately presentable minimal VCs -- Issuer
```

Unsupported protocol/circuit, unpinned or mismatched verification material,
malformed proof, failed public-input relationship, wrong DID/origin/scope/
challenge, expired or consumed challenge, unavailable verifier, and duplicate
active binding all prevent issuance. There is no raw-passport or client-
assertion fallback.

This integration is **Beta** until the exact pinned app/prover/verifier
combination receives an independent security audit. Production requires Cloud
Run IAM invocation restricted to the Issuer workload service account. Cloud
Build's verifier deployment requests IAM checking, but the generic
`scripts/gcp/deploy.sh verifier` currently uses `--allow-unauthenticated`; that
path must be corrected before Passport NFC production enablement (G20).

## 4. Phased Plan（分階段計畫）

### Phase 0 — Cross-cutting foundations (start immediately, runs alongside)

Closes G16, G17. Cheap now, expensive to retrofit.

1. **API versioning — ✅ done 2026-06-13** (closes G16): the app sends
   `x-ansible-protocol: 1` on every relay/appview call; both servers
   advertise `{current, min_supported}` at `GET /api/v1/meta` and enforce
   the minimum via a router plug (missing/newer headers pass; older →
   `426 upgrade_required`, mapped to a friendly "update the app" message).
   Ops carry an independent `schema_version` (column on the relay `ops`
   table, validated `1..current`, kept out of the signed payload so
   signatures stay valid); the app op builder stamps it and sync skips
   unknown-future-version ops instead of misparsing them.
2. **Observability baseline — ✅ done 2026-06-13** (closes G17):
   `GET /metrics` (Prometheus text, outside `/api/*` so the version plug
   doesn't gate it) on relay, appview, issuer, and frontend. Relay exposes
   op-ingest, op-table rows, delta count/latency, signature pass/fail,
   abuse rejections, wake sends, report intake; appview exposes ingest
   folds, ingest lag, timeline/discovery count/latency; issuer exposes
   request/issuance/error counts; frontend exposes request + upstream
   counts. Hand-rolled ETS/atomic registries (no new deps — offline
   constraint); swap to `telemetry_metrics_prometheus_core`/`client_golang`/
   `prom-client` later with identical call sites. Series declared up front
   so they render at 0 before traffic. The specific series each later phase
   needs as exit criteria — op-table growth rate,
   delta-poll QPS, signature verification pass/reject, AppView ingest lag,
   delivery queue depth — defined here so the phases can be measured.

### Phase 1 — Identity recovery & trust policy (launch blockers)

Closes G14, G2, G3; G1 closes via Base Rule 1's explicit reduced-trust
branch (custody-class labeling), **hardware custody itself deferred to
Later by product decision (2026-06-13)** — too high a user barrier now;
the recovery design keeps a custody-agnostic mount point for it.

0. **Identity recovery & re-anchor design — ✅ written 2026-06-13**
   ([design](../superpowers/plans/2026-06-13-identity-recovery-reanchor-design.md),
   v1.1 hardware-deferred): key hierarchy (backupable Ed25519 identity key
   + never-backed-up software device keys), multi-device attestation,
   NIP-49-style passphrase backup, self-certifying hash-chained anchor
   (G15's portability half), re-anchor flows with a 72h recovery veto
   window. Decisions D1 (deferred w/ preserved analysis) and D5 settled.
1. **Recovery implementation** (per the design's task outline): anchor
   object in rust core, backup create/restore + device enrollment + 
   recovery wizard in app, chain-verifying anchor store + re-anchor
   endpoints + veto/alerts on relay. `did_accounts` becomes a cache.
2. **Custody-class labeling (reduced-trust made explicit)**: anchors and
   device records carry `custody_class: software`; registration UX states
   plainly that keys are software-held; fix code comments that overclaim
   enclave custody. This is the constitution-compliant posture until
   hardware ships as an opt-in upgrade.
3. **Memory hygiene**: add `zeroize`/`secrecy` to `ansible_rust_core` secret
   buffers; tests for zeroing.
4. **Compliance-level policy use**: persist `constitution_compliance` on local
   `ForumHost`/`RemoteNode` rows (default `unknown`); discovery ranking,
   board sync gating, and recommendation read it; reason-coded UI label.

Exit criteria: compliance review G14 flips to compliant and G1 to
"compliant via explicit reduced-trust mode"; **a documented, tested
device-loss recovery walkthrough** (lose device A, recover identity on
device B via backup or second device, relay accepts the re-anchor;
remaining enrolled devices receive the identity alert and can veto).

### Phase 1.5 — Canonical identity method (`did:elix`) & trust

Closes G18, G19. Builds directly on Phase 1's self-certifying anchor chain
(that chain *is* the method's operation log). Full design + tasks in the
[layered identity & `did:elix` method plan](../superpowers/plans/2026-06-16-layered-identity-did-method-plan.md).

**Status (2026-06-16):** items 1 (relay), 2, 3 ✅ done + tested (relay suite
317 green; store 37 green; app resolver green). Item 1's **app registration →
`did:elix` swap** deferred to an on-device pass; item 4 (`did:plc` bridge)
scoped but not started — see the [layered identity plan](../superpowers/plans/2026-06-16-layered-identity-did-method-plan.md).

Direction (from the 2026-06-16 identity-model decision): **one root key,
role-specific DID representations, one canonical** — `did:elix` (canonical
social/federation), `did:key` (wallet/VC holder, same key), opt-in
`did:plc` (Bluesky alias only), `did:web` reserved for issuer/org. `did:web`
is never a user identity (relay-domain coupling breaks portability); `did:key`
is never the social identity (can't carry a `service` endpoint or rotate).

1. **`did:elix` canonical + alias binding** (core/app/relay): identifier from
   the genesis anchor CID; DID-document projection from the latest anchor
   (keys + `service` endpoint + `alsoKnownAs`); swap the canonical off the
   `did:plc` stub; wallet `holderDid` becomes the `did:key`.
2. **Issuer Trust Registry** (issuer/relay/app): signed default list of
   `(issuer did:web, credential type)` + user/relay override; VP verify
   consults it (`untrusted_issuer` reason).
3. **Cross-relay resolution protocol v0** (relay/app): federated lookup +
   replicated verifiable index over a configured relay set; resolver verifies
   the returned anchor chain locally (no single authority — answers are
   self-certifying).
4. **Opt-in Bluesky bridge** (core/relay/app): replace the `did_plc.rs`
   JSON-hash stub with spec-compliant DAG-CBOR genesis; mint + `alsoKnownAs`
   bind + publish to `plc.directory` only on explicit opt-in. Identity bridge
   only — atproto **content** interop stays out of scope.

Exit criteria: a new account is `did:elix` canonical with a linked `did:key`;
a user on relay A is resolvable+verifiable via relay B when they federate; a
VP from an unlisted issuer is rejected reason-coded; opt-in users get a
`did:plc` on `plc.directory` while non-opt-in users publish nothing external.

Sequencing note: Phase 1.5 item 1 should align with Phase 1.0's anchor
object and Phase 2's ops/snapshot schema before any freeze — the `did:elix`
operation log and the anchor chain are the same objects.

### Phase 2 — Data-plane integrity & durability

Closes G4, G5, G15 (schema half). Relay + AppView.

1. **AppView independent verification — ✅ done 2026-06-13** (SOSP D-1):
   Elixir `:crypto` Ed25519 verify at fold (the existing `SigVerifier`
   satisfied the "no Rust NIF" call), over the same canonical 6-key payload
   the relay/app sign; only verified ops fold, and a defense-in-depth
   `sig_verified == true` filter on every public read (timeline + discovery)
   guarantees an unverified row can never surface; verification provenance
   (`source`, `verified_at`, `signature`, `anchor_expires_at`) persisted on
   `feed_items`; `appview_ingest_rejections_total{reason}` metric. Anchor-
   expiry enforcement is plumbed + tested but becomes load-bearing only once
   the relay delta carries `anchor_expires_at` (relay-side TODO).
2. **Retain signed payloads — ✅ done** (with item 1): the op `signature`
   is now stored alongside the projection on `feed_items`, so clients/third
   parties can re-verify.
3. **Relay op storage lifecycle — ✅ snapshots + retention done
   2026-06-13; partitioning deferred**: signed, content-addressed snapshot
   format (`GET /api/v1/ops/snapshot`) so AppView rebuilds fold a snapshot +
   delta instead of full history, independently verifiable
   (`SnapshotStore.verify/1`); guarded retention
   (`ANSIBLE_RELAY_SNAPSHOT_RETENTION_DAYS`, default `:infinity`) that prunes
   only aged + snapshot-covered + non-tombstone ops. **Physical time-based
   partitioning of `ops` is a documented TODO** (risky live-table migration);
   snapshot/retention are partition-agnostic.
4. **Relay internal schema separation — ⏳ open**: identity-anchor,
   forum-host, and federation data should live in separable schema/table
   groups with no cross-group joins in hot paths. The relay stays one
   deployable (splitting now would be premature), but each concern keeps its
   own data ownership so a future extraction is a deployment change, not a
   rewrite. Remaining Phase 2 work alongside ops partitioning.

Exit criteria: AppView rebuild-from-snapshot tested ✅; public fold rejects
bad signatures with reason-coded metrics ✅; ops partitions rotating in
staging (pending — with the deferred partitioning work).

### Phase 3 — Push distribution & delivery workers

Closes G6, G7, G8. Relay + AppView + app sync layer.

1. **Op firehose over WebSocket** (Phoenix Channels): AppView subscribes
   instead of polling (`INGEST_INTERVAL_MS` becomes the fallback); app delta
   sync gains ETag/304 + jittered backoff immediately (cheap, ship first).
2. **Delivery workers**: move ActivityPub + messenger outbound fan-out to Oban
   queues with backpressure, retries, and dead-letter visibility; redacted
   reason-coded failure events.
3. **Abuse detection completion**: peer-level invalid-message token bucket +
   security metrics (SOSP C-1 remaining boxes); Redis-backed when `REDIS_URL`
   is set (already the pattern for the rate limiter).

Exit criteria: AppView ingest lag measured via push in staging; zero polling
from AppView under normal operation; delivery queue depth + dead-letter
dashboards exist.

### Phase 4 — Federation completion

Closes G9, G10, G11, G12. Independent of Phases 2–3; can interleave.

1. **Nostr key custody**: Nostr signing keys join the Phase 1 custody model
   (hardware-held or reduced-trust); NIP-49 encrypted export for portability.
2. **ActivityPub federation behaviors**: full inbox activity handling
   (`Follow`/`Accept`/`Reject`/`Undo`), remote reply/mention mapping back into
   domain events, per-instance error tracking.
3. **DNS handle verification**: DNS TXT + HTTPS `/.well-known` lookup as a
   trust-tier input (README 🔜 item).
4. **Reputation labeler extraction**: split VP→tier mapping into a service
   with its own audit log once more than one consumer needs it — extraction is
   conditional, not automatic (decision D3).

### Phase 5 — Scale-out（genesis target）

Closes G13. Only after Phases 2–3 are stable in production.

- Multi-region relay presence per genesis_hosting.md (regional Phoenix +
  global ingress, DID cache handoff).
- Cross-region op distribution — *this* is where GCP Pub/Sub (or NATS)
  replaces Phoenix PubSub if needed (decision D2).
- Multi-AppView reproducible projections (AppView design doc).
- Frontend CDN + WAF (Cloud Armor) per scaling §4.

## 5. Decision Points（待決事項）

| # | Decision | Default position |
|---|---|---|
| D1 | Hardware custody approach (Secure Enclave P-256 vs ES256 migration) | **Deferred (product decision 2026-06-13: user barrier too high)** — device keys are software Ed25519 with `custody_class` labeling; when hardware returns it's an opt-in per-device upgrade via dual-key attestation, zero protocol change; ES256 identity-key migration permanently rejected (makes recovery unsolvable). See the [Phase 1.0 design](../superpowers/plans/2026-06-13-identity-recovery-reanchor-design.md) §D1 |
| D2 | Cross-service op transport at scale: Phoenix PubSub vs GCP Pub/Sub vs NATS | Phoenix Channels single-region (Phase 3); revisit only at Phase 5 multi-region |
| D3 | Standalone labeler timing | Extract only when a second consumer (external AppView or moderation tooling) exists |
| D4 | Oban vs hand-rolled queue for delivery workers | Oban (battle-tested, Postgres-native, no new infra) |
| D5 | Recovery mechanism mix: multi-device attestation, passphrase-encrypted content-key backup, recovery credential — which are launch-required vs later | **Settled (pending owner review):** multi-device attestation + encrypted backup at launch (no new server trust); issuer-assisted recovery credential later behind its own constitution review; social recovery out of scope — see the [Phase 1.0 design](../superpowers/plans/2026-06-13-identity-recovery-reanchor-design.md) |
| D6 | Issuer trust anchor: relay pins a single `ISSUER_DID`/pubkey via env — needs a rotation/multi-key story before first issuer key rotation | Move to a small signed issuer-key document (did:web already serves one) consumed by relay; **superseded/absorbed by the Phase 1.5 Issuer Trust Registry (G19)** which generalizes the single pinned issuer to a governed list |
| D7 | Canonical user DID method | **`did:elix`** (domain-independent, portable, resolved over the anchor chain). `did:plc` demoted to opt-in Bluesky alias; `did:web` reserved for issuer/org; `did:key` is the wallet role of the same root key. See the [layered identity plan](../superpowers/plans/2026-06-16-layered-identity-did-method-plan.md) |
| D8 | Cross-relay resolution beyond a known relay set | v0 = federated lookup + replicated verifiable index (Phase 1.5); global open-membership directory + anti-squat governance = own follow-up spec |

## 6. Sequencing & Ownership（順序與依賴）

```
Phase 0   (cross-cutting)  ── starts now, runs alongside everything
Phase 1   (app/rust/core)  ── 1.0 recovery design gates 1.1–1.2 ──►  launch gate
Phase 1.5 (identity method)── builds on Phase 1 anchor chain; item 1 before
                              Phase 2 schema freeze; items 3–4 can follow launch
Phase 2   (relay/appview)  ──────────►  needed before meaningful external traffic
Phase 3   (relay/appview)  ── after 2 (snapshots make push restart-safe)
Phase 4   (federation)     ── 4.1 after Phase 1; 4.2–4.4 independent
Phase 5   (infra)          ── after 2+3 stable in prod
```

Phases 1 and 2 can run in parallel (different services), but Phase 1.0's
anchor-as-portable-object design should be agreed before Phase 2 freezes the
ops/snapshot schema, so anchors and ops don't diverge. Within each phase,
items are ordered by dependency. Each item should get its own plan file under
`docs/superpowers/plans/` with a Constitution Review section before
implementation, per the AGENTS.md gate.

## 7. Doc Updates This Plan Implies（連動文件）

- `docs/ROADMAP.md` — Now/Next/Later reorganized around these phases (done in
  the same change as this plan).
- `genesis_hosting.md` C-3 — superseded in part: single-region push uses
  Phoenix Channels, not Pub/Sub (noted inline there).
- `sosp.md` A-1/C-1/D-1 TODOs — tracked here as G3/G8/G4; tick there when the
  phases land.
- When a phase completes, update the README component status table and the
  compliance review in the same change.
