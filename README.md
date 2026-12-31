# Ansible / Elix V3 — Pragmatic Low-Friction Architecture

> **Single Source of Truth:** See
> **[docs/ARCHITECTURE_AND_ROADMAP_V3.md](docs/ARCHITECTURE_AND_ROADMAP_V3.md)**
> for the full V3 architecture redesign and execution roadmap, governed by
> **[Engineering Constitution V2.0](docs/superpowers/specs/2026-05-24-tris-aura-engineering-constitution-design.md)**
> (amended 2026-12-09).

A high-trust, bot-resistant discussion network built around **zero-friction
reading (Web First SSR)**, **invisible OS/hardware anti-automation gates**, and
**progressive human verification**, while keeping portable `did:elix` identity
and verifiable Op structures underneath for **Credible Exit**.

V3 decouples surface product UX from protocol sovereignty:

- **Stateless Thin Clients:** Web (SSR/SPA) and lightweight Native App read
  timelines, boards, and threads directly from the **AppView Read Plane** and
  submit standard JSON requests to the **Relay Write & Auth Plane** (no
  client-side Drift/SQLite business sync or default Rust FFI signing).
- **Server-Assisted `did:elix` (`hosted_custody`):** 10-second Passkey / Email
  / OAuth sign-in backed by `httpOnly` session cookies (Web) or
  Keychain/Keystore session tokens (Native App). Relay signs canonical
  `did:elix` ops on the user's behalf with explicit `hosted_custody` labeling
  and a Credible Exit path (content export + future self-custody key takeover).
- **P0 Client Integrity Gate (`ClientIntegrityVerifier`):** Apple App Attest
  (iOS), Google Play Integrity `MEETS_DEVICE_INTEGRITY` (Android), and
  Cloudflare Turnstile (Web) on session issuance and sensitive operations.
- **3-Tier Progressive Trust & Nullifier Ladder:**
  - **Lv.0 (Guest / Basic):** Passkey / Email / OAuth — full public reading,
    likes/follows, posting in open boards (`min_post_tier = 0`).
  - **Lv.1 (Basic Verified Human):** VoIP-filtered SMS OTP with domain-separated
    HMAC nullifier (1 carrier number = 1 account) — unlocks standard verified
    boards (`min_post_tier = 1`).
  - **Lv.2 (High-Assurance Verified Human):** On-demand Passport NFC (and future
    TW FidO / MobileMoica) with domain-separated HMAC nullifier (1 document = 1
    account, 90-day transfer cooldown) — unlocks high-sensitivity boards
    (`min_post_tier = 2`), board creation, polls, and verified-human badges.
- **Transparent Governance:** Chronological vs human-weighted ranking toggle,
  board-level `min_post_tier`, "verified humans only" reply filter, and public
  moderator Audit Logs.

## System Topology (V3 — Modular Monolith)

V3 consolidates the former standalone Relay, Forum Host, and AppView servers
into a **single Elixir/Phoenix Core API** (`ansible_relay/phoenix` + one
PostgreSQL DB + Redis) with **0ms synchronous in-process Read Plane
projections** (eliminating cross-service HTTP Delta polling and dual-DB ops),
while keeping `ops` + `did:elix` signatures intact for Credible Exit and
isolating the **Verification & Nullifier Service** (`ansible_issuer/go` +
`ansible_zkpassport_verifier`):

```text
Clients (Stateless / Thin: Web SSR/SPA + iOS/Android Native App)
  │  Single API Base URL (Read + Write)
  ▼
Elix Core API (Single Phoenix Modular Monolith — ansible_relay/phoenix + PG + Redis)
  • Write & Auth Plane: ClientIntegrityVerifier, session auth, hosted_custody
    server-signed did:elix ops (append-only `ops` log), min_post_tier (0/1/2)
  • Read Plane (0ms in-process projection): /api/v1/explore, /api/v1/home,
    /api/v1/board-feed, /api/v1/thread/:id, /api/v1/search, /api/v1/boards/:id/audit-log
  │
  │  On-demand verification (returns trust_tier only)
  ▼
Verification & Nullifier Service (Isolated Boundary — Go + ZKPassport Verifier)
  • Lv.1: SMS OTP + VoIP filter → domain-separated nullifier
  • Lv.2: Passport NFC (local ZKP preferred / burn-after-verify RAM) / TW FidO
  • Zero persistent raw PII; stores only keyed HMAC hashes in verified_nullifiers
```

## Repository Map

```text
ansible_distribution_frontend/
                          Web First frontend — SSR/SPA public views, OG previews,
                          Turnstile-gated auth, httpOnly sessions
ansible_node/app          Flutter iOS/Android client (transitioning in V3 Phase 1
                          to Thin Client: AppView reads + Relay JSON writes +
                          App Attest / Play Integrity)
ansible_appview/phoenix/  Elixir/Phoenix — AppView Read Plane: folds relay op
                          firehose into PostgreSQL/Redis timelines, search,
                          transparent ranking, and public board/thread views
ansible_relay/phoenix/    Elixir/Phoenix — Relay & Forum Host (Write & Auth):
                          ClientIntegrityVerifier, session auth, server-signed
                          did:elix ops, min_post_tier gating, moderation & audit log
ansible_issuer/go/        Go — Isolated Verification & Nullifier Service boundary
                          (SMS OTP / Passport NFC / future TW FidO, verified_nullifiers)
ansible_zkpassport_verifier/
                          Node — Pinned ZKPassport proof verification (never issues
                          credentials or stores raw passport fields)
ansible_core/             Shared Dart packages (Drift/SQLite sync & VC wallet UI
                          being frozen/removed for public discussion in V3 Phase 1)
ansible_rust_core/        Rust cryptographic core (Ed25519/DID/signing primitives;
                          retained for protocol conformance & Later self-custody)
docs/
  ARCHITECTURE_AND_ROADMAP_V3.md
                          V3 Single Source of Truth (architecture + roadmap)
  ROADMAP.md              Master planning index (V3 active track + V2 archive)
  superpowers/specs/2026-05-24-tris-aura-engineering-constitution-design.md
                          Engineering Constitution V2.0 (highest constraint)
  deployment/             Cloud Run deploy steps, scaling/operations runbook
  security/               SOSP pre-launch security policy
```

## V3 Component & Transition Status

| Component | V3 Status | Notes |
|---|---|---|
| Web First frontend (`ansible_distribution_frontend`) | 🔄 V3 Phase 1–3 | SSR public views & OG previews exist; adding Turnstile auth, progressive Lv.1/Lv.2 verification funnel, and cross-device QR draft handoff |
| Native App (`ansible_node/app`) | 🔄 V3 Phase 1 | Refactoring from V2 Local-first Drift/FFI client to stateless Thin Client (AppView API reads, Relay JSON writes, App Attest / Play Integrity, removing VC wallet UI, hiding multi-host/messenger/federation) |
| AppView Read Plane (`ansible_appview/phoenix`) | ✅ Active / Extending | Primary read plane for Web + Native App (timelines, discovery, search, transparent chronological vs human-weighted ranking) |
| Relay Write & Auth (`ansible_relay/phoenix`) | 🔄 V3 Phase 1–2 | Adding `ClientIntegrityVerifier`, `hosted_custody` server-signed `did:elix` ops, 3-tier `min_post_tier` (`0`/`1`/`2`), and public board Audit Logs |
| Verification & Nullifier Service (`ansible_issuer/go` + `ansible_zkpassport_verifier`) | 🔄 V3 Phase 2 | Consolidating into isolated `verified_nullifiers` engine (domain-separated HMACs, VoIP-filtered SMS OTP `Lv.1`, de-walletized Passport NFC `Lv.2` + 90-day transfer cooldown); zero raw PII persisted |
| Trust-gated boards (`min_post_tier`) | ✅ MVP → V3 Upgrade | Upgrading from binary verified-human gate to `Lv.0` / `Lv.1` (default) / `Lv.2` options + thread-level "verified humans only" filter |
| Content reporting, moderation & Audit Log | ✅ MVP → V3 Upgrade | Reason-coded reports, moderator console, host-scoped tombstones/locks, surfacing public per-board Audit Logs |
| Multi-Relay / Nostr / ActivityPub / `did:plc` / 1:1 Messenger / Self-Custody Key Export | 🧊 Frozen (Later) | Preserved in codebase/protocol layer (`did:elix` + verifiable Ops) and hidden from launch UI until post-PMF |

## Project Navigation

- **[docs/ARCHITECTURE_AND_ROADMAP_V3.md](docs/ARCHITECTURE_AND_ROADMAP_V3.md)** —
  **Single Source of Truth** for V3 architecture redesign, 3-tier trust ladder,
  and Phase 1–3 + Later roadmap.
- **[docs/ROADMAP.md](docs/ROADMAP.md)** — master planning index linking the
  active V3 track and archived V2 specs/plans.
- **[docs/getting-started-dev.md](docs/getting-started-dev.md)** — full dev
  environment setup, per-service run commands, tests, and common pitfalls.
- **[docs/join-development.md](docs/join-development.md)** — contributor entry
  point: service map, constitution gate, and safe verification loops.
- **[docs/architecture/service_architecture_plan.md](docs/architecture/service_architecture_plan.md)** —
  superseded V2 service plan preserved for historical reference (including
  Passport NFC verifier boundary details).
- **Governance:** [AGENTS.md](AGENTS.md) mandates the constitution gate — read
  [Engineering Constitution V2.0](docs/superpowers/specs/2026-05-24-tris-aura-engineering-constitution-design.md)
  and the
  [compliance review](docs/superpowers/specs/2026-05-24-engineering-constitution-compliance-review.md)
  before changing identity, storage, verification, federation, or ranking
  behavior.
- **One-command workflows:** `make help` lists test/analyze targets per
  component; `make dev` boots the backend stack (postgres + relay + appview +
  issuer + frontend) via [docker-compose.yml](docker-compose.yml).

## Getting Started

For the complete guide (databases, env vars, pitfalls), see
[docs/getting-started-dev.md](docs/getting-started-dev.md). Short version:

### Prerequisites

```bash
# Rust toolchain (still required until V3 Phase 1 removes default app FFI path)
curl https://sh.rustup.rs -sSf | sh

# Flutter SDK ≥ 3.10 on PATH
# Elixir ≥ 1.19 + Erlang/OTP 27+ on PATH (relay + appview)
# Go ≥ 1.25 on PATH (verification / issuer service)
# Node.js (distribution frontend + zkpassport verifier)
# PostgreSQL running locally (shared by relay/forum-host; separate DB for appview)
```

### Run Locally

```bash
cd /path/to/Ansible

# 1. Start unified Elix Core API (Write, Auth & Read Plane in one Phoenix service)
cd ansible_relay/phoenix
mix deps.get && mix ecto.create && mix ecto.migrate
mix run --no-halt          # listens on :4001 in dev

# 2. Run Web First frontend server (separate terminal)
cd ansible_distribution_frontend
npm run dev                # listens on :5173 and proxies /api/* to :4001

# 3. Run Flutter Thin Client app (separate terminal)
cd ansible_node/app
flutter run
```

## iOS TestFlight

Run `make ios-testflight` to build and verify the iOS app without uploading.
See [iOS TestFlight release](docs/deployment/ios-testflight.md).

## Key V3 Design Decisions

- **Value first, friction later:** Public threads and boards render via Web SSR
  with dynamic OG previews and zero login wall. Verification is triggered only
  when posting into a gated board, with cross-device QR handoff for desktop
  drafts.
- **Thin Client + AppView Read Plane:** Eliminates Drift/SQLite sync conflicts,
  slow cold starts, and cross-device state divergence while keeping public
  reads fast and cacheable. Private local-first modules (notes, private boards,
  1:1 messenger) remain frozen and fail-closed.
- **Explicit `hosted_custody` with Credible Exit:** Default accounts use
  server-signed `did:elix` over authenticated sessions so users never lose
  access on device swap. Custody class is explicitly disclosed, existing V2
  `self_custody` accounts are never silently downgraded, and portable
  `did:elix` / Op structures preserve future key export and Relay migration.
- **Isolated Verification & Nullifier Engine:** Zero raw phone numbers,
  passport numbers, MRZ, or TW FidO assertions are persisted. Only keyed,
  domain-separated HMAC nullifiers are stored in the isolated Verification /
  Issuer boundary (`verified_nullifiers`) to enforce 1-number-1-account (`Lv.1`)
  and 1-document-1-account (`Lv.2`, with 90-day transfer cooldown).
- **Single official plaza for launch:** Multi-Relay/Host pickers, ActivityPub,
  Nostr, `did:plc`, and 1:1 messenger stay frozen in `Later` to concentrate
  early community liquidity without discarding the underlying protocol work.
