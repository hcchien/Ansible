# Tris-Aura Product Behavior Test Plan

> Status: executable behavior-test catalogue and agent assignment map
>
> Date: 2026-08-10
>
> Scope: all first-party Wallet/App, Core Store/DID, Issuer, Relay, Forum Host,
> AppView, web-publication, federation, messenger, and local AI behaviors.

## Purpose and test rule

This is the master behavior-test plan. A feature is not complete because its
screen renders or its local repository changes: its observable contract must
be covered at every boundary it crosses. Tests are organized by feature so they
can be assigned to separate agents without losing system-level acceptance.

Every case has a stable ID. Implement it as an enabled automated test before or
with the corresponding product work. A currently missing capability produces a
failing test, not a skipped test. The detailed reaction contract is maintained
in [the reaction test plan](2026-08-10-reaction-sync-behavior-test-plan.md)
and is incorporated here as pack `P07`.

## Constitution Review

Applies to P01–P12. This plan is constrained by
`2026-05-24-tris-aura-engineering-constitution-design.md` and the known-gap
review. In particular, each behavior suite must prove, where applicable:

- user-held keys sign identity writes; a service never impersonates a user;
- private/restricted data fails closed and is encrypted before distribution;
- verification exposes only necessary claims and no raw legal identity;
- Relay/Host policy is server-enforced, reason-coded, bounded, and auditable;
- federation host compliance is labeled `constitution_compliant`, `compatible`,
  `unknown`, or `non_compliant`, defaulting missing values to `unknown`;
- external content is visibly external/unverified and user/community policy
  remains the decision point.

Do not mark the product constitution-compliant while the documented hardware
key-storage and external-host policy-use gaps remain open.

## Common test conventions

- **Actors:** `alice`, `bob`, `carol` have different DID keys; `mallory` is an
  unauthorized/tampering actor. Use deterministic test keys and UTC clocks.
- **Layers:** unit = pure domain/serialization; component = repository/service;
  contract = HTTP/Relay/AppView boundary; E2E = real persistence plus at least
  two identities/clients.
- **Oracles:** always assert durable state, emitted signed operation/request,
  response, and user-visible projection where that layer applies.
- **No sensitive fixtures:** raw passports, national IDs, MRZ/DG/SOD, legal
  names, biometric images, private keys, access tokens, and production
  credentials are forbidden from fixtures, logs, assertions, and snapshots.
- **Async behavior:** poll to a declared deadline; do not use arbitrary sleeps.
  An E2E case must state its convergence budget and report timeout diagnostics.
- **Negative paths:** rejection must assert both safe response and no forbidden
  state mutation/public projection.

## Behaviour catalogue

### P01 — Identity, keys, onboarding, and recovery

| ID | Given / When / Then | Layer |
| --- | --- | --- |
| ID-01 | Given supported secure hardware, when an identity is created, then its signing key is non-exportable and the DID resolves to its public key only. | device + Core |
| ID-02 | Given an unsupported desktop platform, when onboarding, then explicit reduced-trust consent is required and UI labels the mode; sensitive paths remain unavailable. | Flutter |
| ID-03 | Given a local identity, when it signs a canonical operation, then verification succeeds only for the exact DID/public key and bytes. | Core unit |
| ID-04 | Given a tampered author, payload, entity, op ID, or signature, when verified, then it is rejected without a state change. | Core/Relay contract |
| ID-05 | Given a registered device, when another authorized device approves it, then it may sign thereafter; an unapproved device cannot. | Core + E2E |
| ID-06 | Given a revoked device, when it attempts identity/private-board actions, then it fails closed and its prior authorization is not revived by sync. | Core + E2E |
| ID-07 | Given recovery initiation, when delay/veto conditions have not elapsed, then recovery cannot take control; an authorized veto blocks it. | Flutter + Core |
| ID-08 | Given successful recovery/key rotation, when old and new devices sync, then the DID continuity/rotation proof is preserved and stale credentials are handled as specified. | E2E |
| ID-09 | Given app restart, backup restore, or migration, then no private key is logged/exported and identity state remains usable only under its declared trust mode. | migration integration |

### P02 — Credentials, verification, and Issuer

| ID | Given / When / Then | Layer |
| --- | --- | --- |
| VC-01 | Given Email OTP verification, when credential issuance completes, then the result is `EmailCredential`/basic assurance, never verified-human. | Go + Flutter |
| VC-02 | Given a successful permitted personhood flow, when a VC is issued, then it binds to the holder, has issuer/status/expiry data, and validates cryptographically. | Go contract |
| VC-03 | Given an expired, revoked, malformed, wrong-holder, or wrong-audience VC, when presented, then verification fails reason-coded and protected action is denied. | Go/Dart |
| VC-04 | Given any issued/presented VC, when inspected, then no raw legal identity, provider assertion, MRZ, passport/national-ID hash, personhood commitment, or biometric appears. | Go/Dart privacy |
| VC-05 | Given duplicate active high-assurance binding, when another account attempts it, then issuer blocks it using a non-reversible scoped key without exposing the source identity. | Go integration |
| VC-06 | Given expiry/revocation/replacement, when the credential is used, then assurance and access state transition according to policy and are visible to the holder. | Go + Flutter |
| VC-07 | Given a verifier requests claims, when user consents or declines, then only selected minimum claims leave the Wallet; decline sends none. | Flutter E2E |
| VC-08 | Given an issuer/network failure, when issuance is retried, then no duplicate credential is created and the user gets a recoverable, non-sensitive error. | Go + Flutter |

### P03 — Local storage, privacy, backup, and migration

| ID | Given / When / Then | Layer |
| --- | --- | --- |
| DAT-01 | Given private content, when saved, synced, searched, backed up, logged, or crash-reported, then it remains local/encrypted and is not sent through public Relay/AppView paths. | Core + integration |
| DAT-02 | Given public/unlisted publication intent, when distributed, then only its distributable fields are serialized; private metadata/tags are excluded. | Core unit |
| DAT-03 | Given storage schema migration/downgrade, when opening an existing database, then user data and operation status survive or the app fails safely with recovery guidance. | Drift integration |
| DAT-04 | Given an encrypted backup, when restored with valid and invalid recovery material, then only authorized restore succeeds and trust mode remains explicit. | Core integration |
| DAT-05 | Given local search, when indexing private and public content, then private results never leave the device or enter remote discovery. | Flutter/Core |
| DAT-06 | Given data deletion/tombstone, when replicas sync, then it is no longer rendered while immutable audit/operation requirements are preserved without content leakage. | Core + E2E |

### P04 — Forum boards, threads, posts, and publication

| ID | Given / When / Then | Layer |
| --- | --- | --- |
| FOR-01 | Given valid board creation/update, when submitted, then board slug/policy are persisted and discoverable with its host/compliance label. | Relay/Host |
| FOR-02 | Given a board policy with tier/membership requirements, when an ineligible author posts/replies, then server rejects reason-coded; eligible author succeeds. | Relay/Host E2E |
| FOR-03 | Given public/unlisted thread/post creation, when locally authored, then Wallet signs/enqueues it and Relay accepts exactly one immutable op. | Flutter + Relay |
| FOR-04 | Given a private thread/post, when publication is attempted, then all public Relay/federation paths fail closed before data leaves trust boundary. | Flutter + Relay |
| FOR-05 | Given original author edit/delete, when accepted, then only that entity changes/tombstones; a foreign author is rejected. | Relay contract |
| FOR-06 | Given concurrent valid edits and a previous-revision requirement, when stale mutation arrives, then compare-and-swap conflict is explicit and content is not silently lost. | Relay integration |
| FOR-07 | Given a thread/post and its replies, when fetched on another device, then ordering, parent/thread association, author provenance, visibility, and deletion state match the canonical op log. | E2E |
| FOR-08 | Given malformed payload, unknown protocol version, duplicate op, or invalid signature, when submitted, then no content becomes public and client keeps/reports retry or rejection status correctly. | contract |
| FOR-09 | Given board rule discovery, when user views a board before posting, then policy/trust requirements and host compliance state are shown. | Flutter |

### P05 — Ops queue, Relay delta, remote sync, and conflict handling

| ID | Given / When / Then | Layer |
| --- | --- | --- |
| SYN-01 | Given any local identity write, when offline, then it is signed, durable pending, locally visible where appropriate, and never falsely marked synced. | Flutter/Core |
| SYN-02 | Given network recovery, when pending ops flush, then accepted/duplicate ops become synced; transient failures stay retryable and permanent failures become rejected. | Flutter + Relay |
| SYN-03 | Given paginated Relay delta and a persisted cursor, when synchronizing across pages/restart, then every eligible op is applied once in log order with no cursor gap. | Relay + Dart |
| SYN-04 | Given duplicate/replayed/out-of-order delta records, when applied, then projection is idempotent and cannot resurrect deleted state. | Dart/Core |
| SYN-05 | Given an invalid signature, unknown future schema, malformed payload, wrong board scope, or unauthorized author in delta, when received, then it is rejected/ignored reason-coded and not projected. | Dart/Relay |
| SYN-06 | Given a dependency arrives late (board/thread before post/reaction), when retry/next page completes, then valid content converges exactly once without cross-board injection. | E2E |
| SYN-07 | Given Relay restart/snapshot rebuild, when a client resumes, then snapshot + delta reconstructs the same authoritative state. | Relay integration |
| SYN-08 | Given sync status UI, when queue has pending/blocked/rejected entries, then it explains state without exposing sensitive payload data and supports explicit retry where allowed. | Flutter |

### P06 — Follow graph, feeds, discovery, and ranking

| ID | Given / When / Then | Layer |
| --- | --- | --- |
| FOL-01 | Given local-only follow, when created, then it changes local feed only and emits no federated operation. | Core + Flutter |
| FOL-02 | Given federated follow/unfollow, when Relay/AppView ingests it, then home timeline fan-out adds/removes only that edge idempotently. | AppView E2E |
| FOL-03 | Given public eligible content from followed authors, when feed is requested, then it appears once with correct provenance; blocked/private/deleted content does not. | AppView contract |
| FOL-04 | Given pagination/restart/cache miss, when timeline is read, then cursor ordering has no duplicates or omissions within documented consistency semantics. | AppView integration |
| FOL-05 | Given discovery/search, when public content/people/boards are returned, then source, trust tier, host compliance, and external provenance are accurately labeled. | Flutter + AppView |
| FOL-06 | Given unknown/non-compliant external host, when ranking/recommendation/sync policy evaluates it, then default behavior is conservative and the decision is user-visible. | policy integration |
| FOL-07 | Given rate-limit, trust, spam, or manipulation signal, when ranking changes, then reason-coded observability exists and no hidden real-name/credential shortcut is used. | Relay/AppView |

### P07 — Reactions

Run all `RXN-A01` through `RXN-E06` from the linked reaction test plan. These
cover signed create/change/remove, Relay active-state uniqueness, aggregate
counts, sync, AppView projection, privacy, and multi-device convergence.

### P08 — Moderation, governance, reports, and notifications

| ID | Given / When / Then | Layer |
| --- | --- | --- |
| MOD-01 | Given a report submission, when sent, then it contains only policy-required context, is authenticated/authorized as required, and acknowledgement never leaks reporter/private data. | Flutter + Host |
| MOD-02 | Given a valid host moderation action, when projected, then affected content is labeled/hidden per board policy and action/reason are visible to affected users unless safety/legal exception applies. | Host + Flutter |
| MOD-03 | Given a moderator without authority or a forged moderation event, when submitted, then it is rejected and cannot alter public projection. | Relay/Host |
| MOD-04 | Given user block/mute/filter, when feeds/notifications load, then matching content is filtered locally/per policy without globally deleting content. | Flutter + AppView |
| MOD-05 | Given temporary restriction/suspension, when it expires, then capability is restored automatically; reason, scope, and duration are auditable. | Relay/Host |
| MOD-06 | Given board governance and exit/migration, when rules change or user leaves, then policy is discoverable and data/identity portability paths remain available. | E2E |
| MOD-07 | Given a notification event, when it is generated/read/dismissed, then it is deduplicated, scoped to recipient, and never reveals private content to another account. | Core + Flutter |

### P09 — Federation and external content

| ID | Given / When / Then | Layer |
| --- | --- | --- |
| FED-01 | Given a public/unlisted eligible item and explicit federation choice, when exported, then canonical author proof/provenance is retained and private fields are excluded. | Relay integration |
| FED-02 | Given private/restricted/unlisted-by-policy content, when federation is attempted, then it fails closed with no outbound request. | contract |
| FED-03 | Given inbound ActivityPub/external content, when surfaced, then it is marked external/unverified with instance and compliance state; it never gains human verification. | AppView + Flutter |
| FED-04 | Given malformed, SSRF-targeting, oversized, or unauthenticated external input, when polled, then it is rejected safely and does not block remaining ingestion. | AppView security |
| FED-05 | Given user opt-in/out and board policy changes, when external lane refreshes, then only jointly allowed content is fetched/shown and revocation removes it. | E2E |
| FED-06 | Given federation retry/replay, when canonical objects are re-ingested, then no duplicate post/follow/reaction is created. | integration |

### P10 — Web sessions and passkey-signed publication

| ID | Given / When / Then | Layer |
| --- | --- | --- |
| WEB-01 | Given web session creation, when Wallet approves scoped request, then session is app-approved, time-bounded, and least-privilege; denial creates no grant. | Flutter + Relay |
| WEB-02 | Given a web post/reply/edit/delete/react, when submitted, then fresh UV WebAuthn proof, DID delegation, canonical operation hash, and authorized scope are all required. | browser E2E |
| WEB-03 | Given expired/revoked/wrong-origin/wrong-RP/wrong-action proof, when submitted, then it fails closed and no accepted operation is created. | Relay/Host contract |
| WEB-04 | Given accepted web action, when Relay/AppView/federation project it, then original author proof survives; Host receipt does not masquerade as author signature. | E2E |
| WEB-05 | Given session credential listing/revocation, when an unauthorized/old session calls it, then access is denied; root DID signature is required where specified. | contract |

### P11 — Encrypted messenger and contact discovery

| ID | Given / When / Then | Layer |
| --- | --- | --- |
| MSG-01 | Given two verified contacts establish a conversation, when messages are sent, then ciphertext—not plaintext—crosses Relay and only intended devices decrypt. | Rust/Dart E2E |
| MSG-02 | Given a new device, when it is not authorized, then it cannot decrypt history; authorized device enrollment receives only allowed key material. | crypto integration |
| MSG-03 | Given message delivery retry, duplicate event, ordering gap, edit/delete, then each device converges without duplicate plaintext or unauthorized resurrection. | E2E |
| MSG-04 | Given contact discovery/handle resolution, when matching, then it uses consented/minimal data and reveals no non-contact membership or identity details. | Dart + Relay |
| MSG-05 | Given backup/recovery/revocation, when a device loses authorization, then message keys obey the documented forward/backward secrecy boundary and UI explains any non-recoverability. | crypto + Flutter |

### P12 — Local AI, content lineage, UX, accessibility, and release gates

| ID | Given / When / Then | Layer |
| --- | --- | --- |
| AI-01 | Given local AI is disabled or provider lacks consent, when summarization/transformation is requested, then no content leaves the device and the user gets an actionable state. | Flutter/service |
| AI-02 | Given an approved external AI provider, when content is sent, then disclosure, selected scope, provider, and review-before-publish behavior match consent; private content follows its boundary. | Flutter E2E |
| AI-03 | Given generated summary/transformation/lineage, when saved/published, then source links, attribution, edit state, and visibility are preserved; generation never auto-publishes. | Core + Flutter |
| UX-01 | Given supported locale, screen size, keyboard/screen reader, theme, or offline state, when core flows run, then controls remain discoverable, localized, accessible, and state changes are announced. | Flutter widget/integration |
| UX-02 | Given notification permissions/platform capability unavailable, when feature is configured, then UI degrades clearly with no false enabled state. | Flutter platform |
| REL-01 | Given a release candidate, when CI runs static analysis, focused behavior suites, migrations, protocol-compatibility, and production-config checks, then release blocks on any required failure. | CI |
| REL-02 | Given telemetry/error reporting, when failures occur, then diagnostics are reason-coded/minimized and contain no credentials, private content, or raw identity. | integration |

## Agent assignment packs

| Pack | Cases | Primary ownership / verification |
| --- | --- | --- |
| P01 Identity | ID-01–ID-09 | `ansible_core/*`, Wallet identity/recovery tests |
| P02 Credentials | VC-01–VC-08 | `ansible_issuer/go`, VC Wallet tests |
| P03 Data | DAT-01–DAT-06 | `ansible_core/store`, publication/privacy tests |
| P04 Forum | FOR-01–FOR-09 | Relay/Forum Host + App publication tests |
| P05 Sync | SYN-01–SYN-08 | Ops queue, Relay delta, remote sync |
| P06 Feed | FOL-01–FOL-07 | AppView + follow/discovery tests |
| P07 Reactions | RXN-A01–RXN-E06 | linked detailed plan |
| P08 Governance | MOD-01–MOD-07 | Forum Host/moderation/notification tests |
| P09 Federation | FED-01–FED-06 | Relay/AppView federation tests |
| P10 Web | WEB-01–WEB-05 | web session/Forum Host/browser tests |
| P11 Messenger | MSG-01–MSG-05 | Rust core + Flutter messenger tests |
| P12 Product quality | AI-01–AI-03, UX-01–UX-02, REL-01–REL-02 | app/service/CI tests |

## Cross-pack release gates

1. Contract tests for identity writes (Forum, Sync, Reaction, Web) must run
   against real Relay persistence and valid distinct signing keys.
2. At least one E2E path per public write type must prove authoring → Relay
   acceptance → second-client projection → AppView read model.
3. All privacy fail-closed cases must pass before a production release.
4. Tests run in CI are mandatory; toolchain-only exclusions must be explicitly
   recorded with an owner and cannot be masked by `skip`/`todo`.
5. A feature's PR lists implemented case IDs, commands/results, and any new
   test fixture/data-retention implications.

