# Engineering Constitution Compliance Review

> Latest addendum: 2027-01-02. Constitution V3.0 supersedes the earlier
> verification requirements. This is a migration checklist, not a deployment
> attestation. Earlier findings remain open unless separately verified.

> Original Review Date: 2026-05-24 (against Constitution V1.0)
> Previous Addendum: 2026-12-09 (aligned with Constitution V2.0 & V3 Pragmatic Low-Friction Architecture; see [ARCHITECTURE_AND_ROADMAP_V3.md](../../ARCHITECTURE_AND_ROADMAP_V3.md))
> Scope reviewed: current specs, Wallet credential flows, Issuer VC issuance,
> Relay reputation mapping, Forum Host discovery, publication/federation guards,
> key-storage hotspots, and V3 architecture transition requirements.

> [!NOTE]
> On 2026-12-09, the Engineering Constitution was formally amended to **V2.0**
> ([2026-05-24-tris-aura-engineering-constitution-design.md](2026-05-24-tris-aura-engineering-constitution-design.md))
> to authorize the V3 Pragmatic Low-Friction Architecture (`hosted_custody`,
> stateless Thin Client public surfaces, P0 `ClientIntegrityVerifier`, and the
> 3-tier `Lv.0`/`Lv.1`/`Lv.2` Nullifier verification ladder). See the
> [2026-12-09 V3 Transition Addendum](#2026-12-09-addendum-constitution-v20--v3-transition)
> at the bottom of this document for V3 compliance gates.

## 2027-01-02 Addendum — Constitution V3.0

### Constitution Review

[Rules 3 and 5](2026-05-24-tris-aura-engineering-constitution-design.md)
replace the prior first-party issuance model. Account custody, public reading,
exit, integrity gates and unrelated moderation rules remain unchanged.
No external provider or production cutover is certified here.

Before claiming compliance, verify the following with implementation and
deployment evidence:

- [ ] Retire first-party NFC capture and raw-ID intake, including legacy
  clients, callbacks and direct API access. Inspect the V3 mobile passport
  flow and MobileMoica start handler. Verify that declining a presentation
  leaves open participation available.
- [ ] Stop new identity, qualification and Trusted Chain issuance and renewal.
  Inventory existing grants, enforce original scope, expiry and revocation,
  notify holders and test withdrawal, deletion and exit independently.
- [ ] For each accepted claim, document independent issuer control, wallet
  interoperability, consent, status checks and trust removal. Test invalid
  holder binding, replay, excessive disclosure and unavailable status.
  Check storage, logs and downstream payloads for evidence leakage.
- [ ] Test eligibility separately from Lv.2 and scoped uniqueness. Include
  concurrent votes, multiple issuers, renewal, replacement and account
  transfer. Verify isolated keyed nullifiers and unlinkability across polls.
  Keep unsupported restricted actions closed with explicit reasons.

## Historical Reviews

## Result

The current specs and implementation are closer to the constitution after this
review, but the repo is not yet fully constitution-compliant. Two concrete
violations were fixed during the review. Two larger gaps remain as launch
blockers or follow-up implementation work.

## Fixed During Review

### Email OTP Is Not Verified Human

Issue:
The legacy Email OTP path was being treated as verified-human/personhood
assurance in Relay reputation mapping and in Wallet UI copy.

Fix:

- Relay now maps `EmailCredential` to `basic`, not `verified_human`.
- Go Issuer legacy `/api/v1/vc/issue` now issues `EmailCredential`, not
  `TrisAuraHumanityCredential`.
- Wallet stores Email OTP credentials as `EmailCredential` with display name
  `Email Verified`.
- Email OTP UI copy now says `Email 聯絡方式驗證`, not identity verification or
  Verified Human.

Constitution rules covered:

- Minimal-disclosure verification.
- Sybil resistance.
- Botnet/coordinated-manipulation resistance.

### Wallet Parser Now Rejects Passport And Personhood Claims

Issue:
The Dart `TrisAuraCredential` parser already rejected TW raw identity claims,
but did not reject passport raw fields or server-side personhood hashes if an
issuer accidentally included them in `credentialSubject`.

Fix:
The parser now rejects passport document fields, local passport IDs,
`national_id_hash`, `passport_number_hash`, raw MRZ, DG/SOD, and face image
claim names.

Constitution rules covered:

- Minimal-disclosure verification.
- Data autonomy.
- Sybil resistance.

### TW Mock Provider No Longer Falls Back To Raw Assertion As Subject

Issue:
The legacy in-memory provider test adapter used the raw `assertion` as a
fallback provider subject when `provider_subject` was missing.

Fix:
The adapter now rejects callbacks that have an assertion but no
`provider_subject`.

Constitution rules covered:

- Minimal-disclosure verification.
- Data autonomy.

## Reviewed As Compliant

### Passport NFC / TW Personhood Binding

The current Passport NFC and TW provider design follows the constitution:

- Passport NFC remains optional.
- Passport raw number stays local and ephemeral.
- Issuer receives only nationality, proof fields, and verifier-approved
  personhood hashes.
- Issuer blocks duplicate active bindings by `national_id_hash` or
  `passport_number_hash`.
- Issued humanity VC does not include raw passport fields, local passport UID,
  national ID hash, or passport number hash.

### Publication And Federation Visibility

The current publication path follows the constitution's local-first and
fail-closed rule:

- `PublicationIntent.canDistribute` rejects private content.
- The in-memory publication repository rejects private publication intents.
- Relay publication intent API rejects `private` visibility.
- Dev signatures are disabled by default and only allowed by explicit dev/test
  config.

### TW Provider Raw Data Retention Specs

Specs now align with the break-glass model:

- Provider subjects and assertions are issuer-boundary data only.
- Raw assertions are discarded by default.
- Any legally required retention path must be documented, scoped, encrypted,
  time-limited, audit-trailed, and user-visible when safe.

### First-Party Web Publication Author Proof

Status: Implemented, pending production ceremony verification.

The first-party web publication path now requires a fresh, UV WebAuthn P-256
assertion bound to a canonical operation hash and the current app-approved web
session. The App creates a time-bounded DID-signed credential delegation;
Forum Host persists an immutable accepted operation and signs only an
acceptance receipt; Relay sync, AppView, and federation preserve the original
operation and proof provenance. The former cookie-only thread endpoint fails
closed with `passkey_author_proof_required`.

This does not raise trust tier, disclose credential claims, or turn the Forum
Host receipt into an author signature. Private visibility is excluded from the
rail. Credential listing is session-bound and revocation requires a root DID
signature.

Production enablement remains gated on running the Relay and App test suites in
an environment with Elixir and Flutter toolchains, configuring the exact
production RP ID/origin and stable Forum Host receipt key, and completing a
browser ceremony test with a real platform authenticator.

Constitution rules affected:

- Identity autonomy.
- Data autonomy and minimization.
- Local-first sync and federation.
- Server non-impersonation.

## Remaining Gaps

### Hardware-Backed Key Storage And Reduced-Trust Mode

Status: Partially implemented.

The mobile identity path now supports non-exportable P-256 keys in Secure
Enclave/Android Keystore, hardware-authorized device approval and revocation,
one-time recovery codes, delayed/vetoable recovery, and hardware-scoped private
board agreement keys. Legacy encrypted-key backup is explicitly reduced trust
and is not the default recovery authority for a hardware identity.

macOS now uses the same non-exportable P-256 hardware identity and key-rotation
path as supported mobile devices. Windows and Linux do not claim hardware
custody: onboarding requires explicit reduced-trust consent, sensitive Issuer
and private-board authority remains unavailable, and unsupported WebAuthn
fails closed. Some legacy DID, PLC, Nostr, Windows/Linux reduced-trust, and
compatibility device-key paths still persist or accept exportable key
material. Those paths prevent a claim of full compliance.

Required follow-up:

- Finish platform-backed signing and attestation for every supported desktop
  and protocol-specific key path.
- Remove the legacy enrolled-device signature fallback after existing clients
  have migrated to hardware identity authorization.
- Prevent raw private key export from the remaining first-party self-custody
  paths and retain explicit reduced-trust labeling where hardware is absent.

Constitution rules affected:

- Identity autonomy.
- Data autonomy.

### External Host Compliance Level

Status: Partially implemented.

Forum Host and Relay discovery now expose constitution compliance level, and
Relay discovery defaults unknown/missing external values to `unknown`. The app
first-run discovery surface parses and displays compliance labels before a user
relies on starter host/board results.

The remaining gap is local persistence and policy use: local `ForumHost` /
`RemoteNode` storage does not yet persist compliance level, and ranking, sync,
recommendation, and trust policy do not yet consume it.

Required follow-up:

- Add `constitution_compliance` to local host records.
- Default unknown external hosts to `unknown`.
- Let first-party ranking, trust, recommendation, or sync policy read the
  compliance level before relying on external host behavior.

Constitution rules affected:

- Scope and compliance.
- Healthy community discussion.
- Minimal global rules with transparent host governance.

## Verification Commands

- `go test -count=1 ./internal/vc`
- `go test -count=1 ./internal/provider`
- `go test -c -o /private/tmp/ansible_issuer_api.test ./internal/api`
- `mix test test/reputation_controller_test.exs`
- `flutter analyze lib/src/tris_aura_credential.dart test/tris_aura_credential_test.dart`
- `flutter test test/tris_aura_credential_test.dart`
- `flutter analyze lib/screens/credential_issuance_wizard.dart lib/screens/add_credential_screen.dart test/credential_issuance_wizard_test.dart test/add_credential_screen_test.dart test/vc_issuer_client_test.dart`
- `flutter test test/credential_issuance_wizard_test.dart test/add_credential_screen_test.dart test/vc_issuer_client_test.dart`

Known local blocker:

- `go test -count=1 ./internal/api` still aborts on this machine with macOS
  dyld `missing LC_UUID load command`. The package compiles with `go test -c`.

---

## 2026-12-09 Addendum: Constitution V2.0 & V3 Transition

Following the formal **Constitution V2.0** amendment (2026-12-09) and adoption
of [docs/ARCHITECTURE_AND_ROADMAP_V3.md](../../ARCHITECTURE_AND_ROADMAP_V3.md),
V1 gaps around desktop/mobile hardware key custody and multi-host local
compliance persistence are no longer V3 launch blockers while `hosted_custody`
and the single-plaza launch mode are active.

In their place, V3 Phase 1–3 implementation MUST satisfy and verify the
following **Constitution V2.0 compliance gates** before claiming full V3
compliance:

1. **Explicit Custody Labeling & Non-Downgrade (Base Rule 1):**
   - `hosted_custody` accounts MUST be visibly labeled as managed/hosted
     custody and MUST NOT claim `self_custody`.
   - Existing V2 `self_custody` accounts MUST NOT be silently downgraded to
     `hosted_custody`.
   - Relay-signed ops MUST retain canonical `did:elix` and verifiable Op
     structures so Credible Exit (content export and future key export /
     self-custody takeover) remains intact.
2. **Thin Client Private-Data Fail-Closed & Draft TTL (Base Rule 2):**
   - Removing Drift/SQLite business sync applies strictly to public discussion
     surfaces; frozen private content (private notes/boards, 1:1 E2E
     messenger) MUST NOT be silently migrated to unencrypted server storage.
   - Cross-device staged drafts (desktop draft → mobile QR NFC verification →
     auto-publish) MUST disclose server staging clearly, enforce a bounded
     TTL, and auto-delete upon publish or expiry.
3. **Verification Service Isolation & Nullifier Hygiene (Base Rules 3 & 5):**
   - `verified_nullifiers` MUST live inside the isolated Verification / Issuer
     boundary with domain-separated keyed HMACs
     (`HMAC-SHA256(Server_Pepper, "elix:nullifier:v1:<source>:" || Normalized_Unique_ID)`).
   - Raw phone numbers, passport fields, MRZ, chip data, and TW FidO/MobileMoica
     assertions MUST NEVER be persisted to DBs or leaked into Relay Ops,
     AppView read models, or logs (memory-only burn-after-verify; local
     ZKPassport proving preferred where available).
   - `Lv.1` (VoIP-filtered SMS OTP) and `Lv.2` (Passport NFC / TW FidO) MUST
     remain distinct tiers; Email OTP stays `Lv.0`.
   - `Lv.2` account transfer MUST enforce the 90-day cooldown and atomically
     downgrade the prior account to `Lv.0`.
4. **Reason-Coded P0 Client Integrity Gate (Base Rule 4):**
   - `ClientIntegrityVerifier` (App Attest / Play Integrity
     `MEETS_DEVICE_INTEGRITY` / Turnstile) rejections MUST emit explicit reason
     codes and preserve graceful lower-trust fallbacks for non-attestable
     environments (e.g. Web).
5. **Transparent Board Governance (Base Rules 6 & 7):**
   - Boards MUST surface `min_post_tier` (`0`/`1`/`2`) before posting, provide
     explicit chronological vs human-weighted feed ranking toggles, and expose
     reason-coded public moderator Audit Logs.


## 2026-12-10 Addendum: Web Integrity Provider

The product decision now selects Google Cloud reCAPTCHA Enterprise for Web.
The prior Turnstile references describe the earlier design. Compliance requires
server-side validity, hostname, exact action, age and risk-score checks; provider
errors must fail closed. Browser security processing must be disclosed and must
not receive account identifiers, private content or identity documents. No
higher trust tier is inferred from an assessment. Deployment and real Passkey
ceremony verification remain required; this addendum does not close unrelated
compliance gaps.
