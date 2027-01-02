# Tris-Aura / Elix Engineering Constitution

> Status: Product and engineering base rules
> Version: 3.0 (2027-01-02, external credential verification)
> Scope: Web and Native clients, Verifier, Relay, Forum Host, AppView,
> legacy Issuer and Wallet components, and federation adapters

## Purpose

This constitution is the highest product and engineering constraint for
Tris-Aura / Elix. Feature specs, APIs, data models, storage decisions,
moderation systems, and federation adapters must be evaluated against these
rules before implementation.

Tris-Aura / Elix is not a fully anonymous system and is not a real-name social
network. The product goal is a high-trust, low-friction public discussion
network with portable identity (`did:elix`), credible exit, and strong
integrity controls against AI bots, spam, coordinated manipulation, and Sybil
attacks. The system may verify that an account represents a unique human, but
it must not retain or expose who that person is unless the user explicitly
chooses to disclose that information.

## V3.0 Decision — External Credential Verification (2027-01-02)

Elix verifies evidence issued independently of Elix. Holders choose when to
present it. Communities define which qualifications matter for a specific
action. Public participation remains possible under a pseudonym.

Rules 3 and 5 and the transition below supersede earlier permissions for
first-party document processing, identity issuance, Silent Wallet issuance
and automatic links between attributes and trust tiers. The decision applies
regardless of service names or deployment boundaries. It changes the product
requirements, not the deployment status.

## Earlier Decisions

The following decisions remain in force only where consistent with V3.0.

### V2.0 (2026-12-09 — V3 Pragmatic Low-Friction Architecture Amendment)

To resolve cold-start onboarding friction, client-side sync failures, and
wallet mental-model overhead while preserving privacy, anti-Sybil guarantees,
and Credible Exit, V2.0 formally amends V1.0 in five scoped areas:

1. **Identity Custody (Base Rule 1):** Authorizes explicit `hosted_custody`
   (server-assisted custody and Relay-signed `did:elix` ops over authenticated
   sessions) as the default low-friction custody class alongside `self_custody`
   (hardware-backed or reduced-trust user-held keys). Existing `self_custody`
   accounts MUST NOT be silently downgraded, custody mode MUST be disclosed,
   and all data structures MUST preserve `did:elix` portability and a Credible
   Exit path (content export and future key export / self-custody takeover).
2. **Thin Client & Public Discussion Surfaces (Base Rule 2):** Authorizes a
   stateless Thin Client architecture (direct AppView reads and Relay JSON API
   writes without local Drift/SQLite business-data sync) for public discussion
   surfaces, plus explicitly disclosed, short-lived (TTL-bounded) server-staged
   drafts for cross-device verification handoff. Private content (private
   notes, private boards, 1:1 E2E messaging) remains fail-closed and MUST NOT
   be silently migrated to unencrypted server storage.
3. **Verification & Nullifier Boundary (superseded by V3.0):** The earlier
   first-party document verification and tier policy is historical only.
   Rules 3 and 5 now govern all verification decisions.
4. **Client Integrity Gates (Base Rule 4):** Authorizes P0 hardware/platform
   attestation and bot gates (Apple App Attest, Google Play Integrity
   `MEETS_DEVICE_INTEGRITY`, Cloudflare Turnstile) on session issuance and
   sensitive actions, with reason-coded enforcement and lower-trust fallbacks.
5. **Single Official Plaza Launch (Base Rules 6 & 7):** Permits focusing early
   UX on a single official plaza (hiding multi-Relay/Host pickers, federation
   settings, and 1:1 messenger until post-PMF) while keeping board-level
   `min_post_tier`, transparent ranking toggles, public moderator Audit Logs,
   and portable exit semantics.

### V3 Direct Content Storage (2026-12-09 Product Decision)

V3 first-party hosted writes MUST directly persist current server-side content
rather than append Ops or depend on an Op projector. Publication and edits MUST
retain a verifiable, domain-separated signature over the resulting content
version; deletion MUST remove the published body and record a signed tombstone.
Author ownership, current qualifications, and board policy remain enforced at
write time. Draft auto-publication follows the same acceptance path.

A current publication signature does not imply an append-only history, offline
sync, or self-custody. Legacy V2 Op storage MAY remain isolated for existing V2
interfaces and one-time migration. Content export, key takeover, and federation
are Later work; preserving portable identity and signed document structure does
not imply those features have already shipped. This decision supersedes the
V2.0 amendment's requirement for Op-shaped storage on the V3 hosted path.

### Web Integrity Provider (2026-12-10 Product Decision)

The first-party Web integrity gate uses Google Cloud reCAPTCHA Enterprise
instead of Cloudflare Turnstile. This supersedes the provider named in the
2026-12-09 amendment; the mandatory integrity gate itself is unchanged.
The backend MUST validate token validity, exact action, allowed hostname,
freshness, and the configured risk-score threshold before issuing a session.
Missing configuration or provider failure MUST fail closed with reason codes.
The Web client MUST disclose Google security processing before the protected
action; it MUST NOT transmit account identifiers, private content, document
proofs, or signing keys to reCAPTCHA. Provider signals MUST NOT become legal
identity claims, personhood qualifications, or content-ranking signals.
Cloud Run SHOULD use its attached service identity for assessments without
persistent service-account keys. Public browsing remains available without
running a security assessment.

## Normative Terms

- `MUST` and `MUST NOT` are hard requirements for first-party systems.
- `SHOULD` and `SHOULD NOT` are expected defaults. A deviation requires a
  documented product, security, or legal reason.
- `MAY` means the behavior is allowed but not required.
- `First-party systems` means Tris-Aura / Elix-operated Web and Native clients,
  isolated Verifier and nullifier store, Relay, Forum Host, AppView, legacy
  Issuer and Wallet components, and first-party federation adapters.
- `External hosts` means third-party federation hosts, relays, app views, or
  community servers that interoperate with Tris-Aura / Elix.

## Scope And Compliance

First-party systems MUST fully comply with this constitution.

External hosts are not required to fully comply to interoperate, but their
compliance level MUST be visible whenever their content or behavior is surfaced
to users and affects trust, distribution, ranking, access control, moderation,
or identity verification.

Compliance levels:

- `constitution_compliant`: the host claims and demonstrates compatibility with
  all applicable MUST and MUST NOT rules.
- `compatible`: the host interoperates but does not fully implement or disclose
  every rule.
- `unknown`: the host's behavior has not been evaluated.
- `non_compliant`: the host is known to violate one or more hard rules.

When external hosts are enabled, Clients and AppView SHOULD let users,
communities, and first-party defaults use compliance level when deciding
whether to display, recommend, rank, sync, or trust content from an external
host.

## Conflict Priority

When rules conflict, first-party systems MUST resolve the conflict in this
order:

1. Minimize irreversible identity harm.
2. Preserve data autonomy, explicit consent, and credible exit.
3. Preserve system integrity against spam, AI bots, coordinated manipulation,
   and Sybil attacks.
4. Preserve community governance with transparency and exit.
5. Minimize censorship and global platform-level rules.

System integrity MAY justify hardware/client attestation, additional
verification, rate limits, proof of work, labels, or temporary restrictions. It
MUST NOT justify persistently collecting raw legal identity, publishing private
data, or silently weakening user control.

## Exception Model

First-party systems MUST NOT create silent exceptions to this constitution.

Break-glass exceptions MAY be used only for:

- active security incidents,
- clear legal obligations,
- immediate user safety risks.

Every exception MUST be limited by purpose, time, data scope, and affected
systems. It MUST leave an audit trail. Affected users or communities SHOULD be
notified when notification does not create additional legal or safety risk.

Break-glass access MUST NOT create a new document collection path.
Raw passport numbers, national ID numbers, legal names, birth dates, addresses,
phone numbers, provider assertions, biometric material, and user-held private
keys MUST NOT become available through a default break-glass path. Access to
raw legal identity requires explicit user disclosure or a specific legal
process.

## Base Rule 1: Identity Autonomy And Credible Exit

First-party systems MUST make identity custody and identity strength explicit,
and MUST preserve portable `did:elix` identity semantics and a Credible Exit
path even when offering low-friction hosted accounts.

Authorized custody classes:

- `hosted_custody` (Server-assisted / Reduced-Trust Hosted Mode): permitted as
  the default onboarding path in V3. The user authenticates via Passkey, Email,
  or OAuth (`httpOnly` session cookie on Web; Keychain/Keystore session token
  on Native App), and the first-party Relay signs canonical `did:elix` ops on
  the user's behalf.
- `self_custody` (Hardware-backed or explicitly labeled reduced-trust
  user-held keys): users control their primary signing keys directly without
  operator signing authority.

First-party systems MUST:

- make both custody class (`hosted_custody` vs `self_custody` /
  `reduced_trust`) and trust tier (`Lv.0`, `Lv.1`, `Lv.2`, or external host)
  explicit wherever custody or trust matters,
- keep user-held signing keys in platform secure hardware or an explicitly
  labeled reduced-trust mode whenever `self_custody` is claimed,
- maintain canonical `did:elix` identifiers and verifiable signed publication
  documents in `hosted_custody` so accounts and content remain structurally
  portable; V3 direct CRUD does not require Op storage or projection,
- provide a Credible Exit roadmap/contract allowing users to export their
  public posts/data and, as self-custody unlocks, take over or rotate their
  `did:elix` signing authority to self-custody or another Relay,
- support recovery or rotation for `self_custody` accounts without making the
  operator the sole authority over the user.

First-party systems MUST NOT:

- require raw legal identity as the default account creation path,
- claim an account is `self_custody` when a Relay holds or can sign with its
  key,
- silently downgrade an existing `self_custody` account to `hosted_custody`,
- trap user-authored public content in a non-exportable proprietary format that
  breaks `did:elix` portability.

## Base Rule 2: Data Autonomy And Thin-Client Public Surfaces

Public discussion surfaces MAY operate on a stateless Thin Client model (Web
SSR/SPA and lightweight Native App reading directly from AppView APIs and
writing user-initiated public actions to Relay APIs without local Drift/SQLite
business-data replication).

Private or restricted user data MUST remain local or user-controlled unless the
user explicitly chooses a specific publication, sync, backup, presentation, or
handoff path.

First-party systems MUST:

- fail closed for private content (if private notes, private boards, or 1:1 E2E
  messaging are frozen or disabled in a release, existing local private data
  MUST NOT be silently migrated to unencrypted server storage),
- clearly distinguish public publication actions from local/unpublished state,
- encrypt private or restricted data before it leaves the user's trusted
  boundary,
- if cross-device draft handoff (e.g. desktop draft staged while completing
  mobile verification) uses server-side staging, disclose this clearly to the
  user, keep staging strictly scoped and short-lived (bounded TTL), and delete
  staged drafts automatically upon publish or expiry,
- show users which claims or content will be presented to a verifier or
  published externally,
- retain only data needed for the declared purpose.

First-party systems MUST NOT:

- treat unlisted, staged, or federated content as private,
- send private content to relays, external hosts, analytics, logs, crash
  reports, or AI services without explicit user intent and a matching privacy
  boundary,
- make backup, sync, or federation opt-out when the data is sensitive.

## Base Rule 3: External Credentials And Minimal Disclosure

### Roles and authority

- An independent issuer establishes facts within its authority, controls its
  signing keys and manages credential expiry and revocation. Elix MAY provide
  software for independent operation. A separate endpoint or key controlled
  by Elix does not establish independence.
- The holder chooses a compatible wallet and approves each presentation.
  Elix MUST NOT require its own wallet, custody of external credentials or
  disclosure of wallet recovery material.
- Elix acts as Verifier. It MUST NOT issue or reissue identity, personhood,
  community witness or eligibility credentials, including by converting an
  external proof into an Elix VC. An internal, expiring authorization decision
  is permitted. It MUST NOT become a portable attestation. Account login,
  signed publications and moderation records remain separate.
- First-party clients and services MUST NOT scan passports, collect document
  images, read chips or request raw legal identity for qualification, even
  temporarily. This includes national ID entry for a third-party callback.
  An independent wallet MAY prove facts derived from a document if the proof
  satisfies these rules. Simply delegating document capture to an embedded
  SDK does not qualify.

### Acceptance policy

Before requesting a proof, Elix MUST publish the action, precise claim,
accepted issuers and evidence, reason for the request, retention period and
consequence of declining. The holder MUST see what leaves the wallet and
consent before disclosure. Consent to verification does not authorize a
public badge, demographic analysis or reuse for another purpose.

Holders MUST be able to withdraw an authorization and remove its associated
private state, subject to disclosed, time-limited duplicate prevention.

The Verifier MUST maintain a versioned, auditable policy per claim covering
issuer authority, trusted keys and rotation, credential types and semantics,
accepted proof formats, assurance, validity, status freshness and removal
of trust. Multiple issuers and wallets MAY qualify under the same criteria.
A valid signature alone does not establish authority. No provider is approved
by being named in a design or by identifying itself in a presentation.

For each presentation the Verifier MUST:

1. Validate the issuer proof, approved schema, requested predicates, validity
   interval and current status under that policy. Use privacy-preserving
   status checks that do not reveal the holder's discussion or activity to
   the issuer.
2. Verify holder control and bind the presentation to the intended verifier,
   authenticated account, action and a fresh, expiring single-use challenge.
   Keep account and discussion context local to the Verifier where possible.
   Combined proofs MUST concern the same holder without introducing a global
   identifier.
3. Reject replay, untrusted sources, excess disclosure, missing evidence or
   stale status. When assurance cannot be established, deny only the action
   requiring it and explain how to retry or appeal without exposing claims.

### Data boundary

Request only necessary predicates. Reject integrations requiring names,
document or certificate numbers, full birth dates, addresses, raw biometrics,
MRZ, chip contents, or stable cross-service identifiers. Do not accept a
deterministic digest of a legal identifier as a privacy substitute.

Process presentations, provider assertions and transient verification inputs
only in memory inside the isolated Verifier. Never persist them or send them
to Relay, AppView, logs, analytics, crash reporting, AI or federation. The
same isolation applies to transient phone numbers and OAuth subjects used
for Lv.1. Encrypt private exchanges in transit.

Retain only the minimum private authorization state needed to enforce scope,
account binding, policy version, expiry and revocation. Bound retention by
purpose and evidence validity, then delete it. Keep duplicate prevention
separate under Rule 5. Other services SHOULD receive only the applicable
decision and expiry. They MUST NOT receive the underlying evidence or a
profile of unrelated qualifications. Audit policy changes and reason codes
without recording presentations, witness relationships or identifiers that
link participation across topics.

## Base Rule 4: Botnet And Coordinated-Manipulation Resistance

The system MUST reduce the influence of AI bots, cheap accounts, automation,
spam, and coordinated manipulation without requiring real-name public identity.

First-party systems MUST:

- enforce a P0 Client Integrity Gate (`ClientIntegrityVerifier` using Apple App
  Attest, Google Play Integrity `MEETS_DEVICE_INTEGRITY`, and Google
  reCAPTCHA Enterprise on Web) on session issuance and sensitive actions (registration/login,
  phone binding, credential presentation, board creation),
- apply stricter posting/action limits to lower-trust identities (`Lv.0` vs
  `Lv.1` vs `Lv.2`),
- make trust tier upgrades depend on verifiable cryptographic or operational
  evidence,
- keep integrity rejections, rate limits, suspensions, ranking penalties, and
  labels explicitly reason-coded,
- make temporary restrictions time-bound when possible,
- preserve enough audit information to explain enforcement decisions.

First-party systems SHOULD:

- provide a graceful, explicitly labeled lower-trust path (such as Web +
  reCAPTCHA Enterprise or `Lv.0` read/limited access) rather than silently banning users
  on non-attestable environments,
- prefer friction, ranking, rate limits, and community controls before global
  content removal,
- separate spam or manipulation signals from political, social, or cultural
  viewpoint judgments.

First-party systems MUST NOT:

- assign higher trust tiers without verified cryptographic or operational
  evidence,
- use hidden real-name identity or opaque client-side software fingerprinting
  as a general anti-abuse shortcut.

## Base Rule 5: Account Trust, Eligibility And Scoped Uniqueness

### Independent decisions

Board and deliberation policies MUST distinguish the following decisions
and disclose requirements separately for each action (post, participate,
vote, create or moderate). Keep `min_post_tier` for account trust.

- `Lv.0` permits public reading, basic interactions and posting on open
  boards. Passkeys authenticate accounts. Email OTP alone remains Lv.0.
- `Lv.1` verifies an anti-bot account binding, such as one active account per
  verified Google or GitHub subject or eligible carrier number. It does not
  establish a unique person.
- `Lv.2` requires independently verified, high-assurance personhood and
  uniqueness across all accepted sources for the account tier. No document,
  device, OAuth login, attribute or witness count alone grants Lv.2. A
  topic-only proof MUST NOT upgrade an account. Keep Lv.2 requirements
  closed to new grants if no approved source meets them.
- **Eligibility** is a set of independently proven predicates. For example,
  `twn_citizen` means ROC nationality only. Household registration, current
  residence, electoral eligibility and self-identification are distinct.
  Neither language, location, a phone prefix nor a social witness establishes
  nationality. Request `age_18_plus` instead of a date of birth. No tier
  implies an attribute and no attribute implies another. Missing proof means
  unknown, not false.
- **Community witness** evidence (Trusted Chain) can attest only to the
  witnessed interaction. Keep relationships private and participation
  voluntary. Preserve withdrawal and revocation. Witnesses MUST NOT bootstrap
  personhood, citizenship or voting rights.
- **Participation uniqueness** applies to the declared scope. A vote may
  require both an eligibility predicate and one participation per person.
  A valid credential alone does not establish either uniqueness or that a
  vote has not already been cast.

### Duplicate prevention

Use the narrowest scope that satisfies the stated rule, such as one poll.
Account-level uniqueness MUST be separately justified and MUST NOT be
reused as a public or per-poll identifier. Require evidence that remains
consistent within scope across re-presentation, renewal, device changes and
all accepted issuers for a person-level claim. Lv.1 only requires consistency
within its declared provider and subject scope. If cross-source uniqueness
cannot be established, restrict acceptance to a proven set or disable the unique-person action.
Never advertise per-account or per-document counts as one person, one vote.

The isolated Verifier MUST store only keyed, domain-separated, irreversible
nullifiers in `verified_nullifiers` for duplicate detection. Never use raw
identifiers as duplicate keys. Never expose nullifiers in profiles, ordinary
presentations, credentials, Relay, AppView, logs or federation. Enforce
uniqueness atomically, including concurrent attempts. Set explicit retention,
rotation, expiry, suspension, revocation and replacement rules. A transfer
MUST NOT reset a consumed vote. Lv.2 account transfers require a 90-day
cooldown and atomic invalidation of the prior binding. Preserve unrelated
valid grants.

### Ordinary Login And Verification Validity (2026-12-09 Clarification)

Ordinary login MUST reuse still-valid verification qualifications bound to the
same authenticated account only within their approved scope. Session expiry,
logout, or ordinary re-login MUST NOT by themselves require a fresh
credential presentation.
Session lifetime and qualification lifetime are independent: successful login
MUST NOT automatically upgrade assurance, extend qualification validity, or
restore revoked qualifications.

First-party write APIs MUST authorize restricted actions against the account's
current effective qualifications and board policy, rather than client-supplied
claims or stale session snapshots. Expired, revoked, or suspended qualifications
MUST NOT authorize restricted actions even while a session remains valid;
unaffected qualifications remain subject to their own validity and policy.
Failures MUST be reason-coded with an appropriate re-verification or recovery
path. Existing client-integrity gates still apply to login.

### Transition from first-party issuance

- Retire first-party passport NFC, raw-ID verification and new first-party
  credential issuance, including renewals and passport-dependent witness
  issuance. Cover old clients and server endpoints as well as visible UI.
  Preserve private withdrawal, revocation, deletion and exit paths.
- Inventory existing grants and evidence before migration. Preserve existing
  valid authorizations only within their original scope and expiry, subject
  to ongoing validity checks. Never relabel them as external evidence,
  silently extend them or import a legacy identifier into a new scope.
  Notify affected holders of deadlines and alternatives. Do not erase
  holder-controlled credentials or change account custody.
- When an external source is unavailable, preserve public reading and open
  participation. Do not fall back to collecting documents or silently lower
  a restricted action's requirements.

## Base Rule 6: Healthy Community Discussion

The product SHOULD optimize for durable, readable, and accountable discussion,
not maximum engagement at any cost.

First-party systems SHOULD:

- let boards / Forum Hosts define board-level rules, posting permissions
  (`min_post_tier`: `Lv.0` / `Lv.1` / `Lv.2`), and moderation policy,
- support user and community filters (such as "verified humans only" reply
  filtering),
- offer transparent feed ranking controls (explicit chronological vs
  human-weighted ranking toggle),
- make trust tier (`Lv.0`/`Lv.1`/`Lv.2`), custody class when relevant, and
  moderation state visible enough for participants to understand discussion
  context,
- design ranking and distribution to reduce spam and manipulation.

Forum Host / board governance MUST be transparent and escapable:

- users SHOULD be able to leave, mute, block, export their data, and (as
  federation/self-custody unlocks) migrate or choose another host,
- board rules and required `min_post_tier` SHOULD be discoverable before
  posting,
- moderation actions (removals, locks, bans) MUST be reason-coded and recorded
  in a public board Audit Log unless disclosure creates an immediate safety or
  legal risk.

## Base Rule 7: Minimal Censorship And Minimal Global Rules

System-level rules MUST be limited to security, spam, bot/automation defense,
Sybil resistance, coordinated manipulation, privacy violations, legal
obligations, and high-risk harm boundaries.

During cold-start launch, first-party clients MAY default to a single official
plaza (hiding multi-Relay/Host pickers, external federation toggles, and 1:1
messenger) to focus early community liquidity, provided that portable data
structures (`did:elix` and verifiable publication documents) and a Credible
Exit roadmap are preserved.

First-party systems MUST:

- keep value judgments and community norms as close to the board, community, or
  user filter layer as practical,
- distinguish board-level moderation from system-level enforcement,
- preserve user exit and future interoperability wherever possible.

First-party systems MUST NOT:

- present a single board's or host's local moderation decision as a universal
  truth about a user or content item,
- silently suppress content across the whole network without a reason-coded
  system-level basis,
- rely on opaque global ranking or moderation rules that cannot be explained at
  least at the category level.

## Review Checklist

Every new feature spec and implementation that touches identity, storage,
sync, verification, federation, moderation, ranking, or community governance
MUST answer these questions in a `Constitution Review` section:

1. What identity custody class (`hosted_custody` vs `self_custody`) and trust
   tier (`Lv.0`/`Lv.1`/`Lv.2`) are involved, and is custody/strength explicit?
2. What data leaves the local device, and is it public publication, disclosed
   short-lived staging, or private data (which must fail closed / be
   encrypted)?
3. What is the minimum claim needed for the decision?
4. Are raw legal identity fields, phone numbers, provider assertions, raw
   passport/chip data, private keys, or biometric data excluded from persistent
   DBs, Relay payloads, AppView read models, logs, and federation payloads?
5. Does the feature change client-integrity checks, trust tier, ranking, rate
   limits, access, or moderation state? If so, are reason codes and audit trails
   explicit?
6. Does the feature create a duplicate-prevention nullifier? If so, is it
   keyed, domain-separated, non-reversible, isolated in the Verification
   Service boundary, and backed by clear transfer/revocation rules?
7. Can users browse/exit without lock-in (lower-trust read/open paths, data
   export, Credible Exit)?
8. If the feature surfaces an external host, is that host's compliance level
   represented or discoverable?
9. Who independently establishes each claim, who controls the issuer keys,
   and how are wallet choice, consent, holder binding, replay prevention,
   status checks and withdrawal verified?
10. Are account trust, each eligibility predicate and uniqueness evaluated
    separately? What prevents duplicate participation across accepted sources,
    and what remains available if evidence cannot be established?

## Current Engineering Implications (Constitution V3.0)

- Reading public discussions MUST remain zero-login (Web First SSR, no login
  wall).
- `hosted_custody` (server-signed `did:elix`) is the default V3 onboarding path
  for new accounts; custody mode MUST be disclosed clearly, existing V2
  `self_custody` accounts MUST NOT be silently downgraded, and Credible Exit
  (content export + future key takeover) MUST remain architecturally preserved.
- Removing Drift/SQLite business sync applies to public discussion surfaces;
  private notes/boards/1:1 messenger remain frozen/local and fail-closed.
- `ClientIntegrityVerifier` (App Attest / Play Integrity / reCAPTCHA Enterprise) runs on
  session issuance and sensitive actions with explicit reason codes and
  non-attestable fallbacks.
- Treat the existing Issuer service name as a legacy implementation detail.
  New qualification paths MUST verify external evidence under Rules 3 and 5.
  A provider integration requires demonstrated claim semantics, minimal
  disclosure, lifecycle tests and, where required, scoped uniqueness.
- Retain the distinction between Lv.1 anti-bot checks, Lv.2 personhood and
  optional eligibility predicates. Email OTP alone remains Lv.0.
- Every board MUST expose `min_post_tier` (`0`/`1`/`2`) up front and publish a
  reason-coded moderator Audit Log.
