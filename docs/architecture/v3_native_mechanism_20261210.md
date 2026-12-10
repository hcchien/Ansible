# V3 native mechanism rewrite — 2026-12-10

## Scope and contract

The existing native V3 entry point and screens now use a single Core origin for
public reads, hosted authentication, content CRUD, voting and verification.
Page design/navigation redesign is a separate product task. This change does
not publish a store build, alter Core deployments, migrate existing self-custody
identities, or erase legacy private databases/keys.

- `POST /api/v3/content` publishes current content. `PATCH` and `DELETE` use
  `expected_revision`; conflicts are returned to the caller without automatic
  retries. No Op queue, local signing, projection or Delta Sync participates.
- Each accepted publication is signed by Core. Receipts and public feed DTOs
  retain publication ID, revision, signature, signed document and signing key
  metadata. Server-reported `sig_verified` is not independent client crypto
  verification.
- Home, explore, board feed, thread and search query Core directly. Sorting and
  minimum tier filtering are server parameters, so filtering precedes paging.
  Human-only views require wire tier `2`, the third level; OAuth tier `1` is
  account verification, not personhood.
- Passkey and verified email authentication are available at the service layer.
  The existing sign-in screen continues to use Passkeys. Unverified handle/email
  login methods were removed. Platform integrity checks remain enabled.
- The current native bearer contract supports iOS/Android. Unsupported desktop
  authentication fails before making login requests and directs callers to the
  web client; it never claims to be an iOS device or stores an empty web token.

## Session and qualification lifecycle

Session state is stored in Keychain/Keystore under its Core origin. Old unscoped
session records are not adopted automatically: an existing tester may need to
sign in again. Reading remains available without authentication.

On startup/resume, a valid session refreshes `/api/v3/auth/me`. Ordinary login
reuses the server's still-valid qualifications and does not present VCs or scan
NFC. Session expiry/revocation clears only the session. Qualifications remain
server-owned and can expire independently.

Each write uses the captured session. Explicit session failures invalidate that
session; incorrect OTP, network errors and qualification failures do not
indiscriminately sign the user out. A qualification rejection refreshes account
state without retrying the publication or launching verification. Concurrent
logout/account changes reject late results, and an older account refresh cannot
overwrite a newer verification result. Secure-store writes are serialized.

## Verification and wallet

OAuth account verification opens the provider's HTTPS authorization page and
accepts only the exact `elix://oauth/callback` route. State, provider, callback,
expiry and initiating session are bound together; state is single-use. Callback
registration is included for iOS and Android. Process restart or logout cancels
the in-memory flow; the user must start it again. OAuth is account qualification
binding here, not an invented OAuth login endpoint. Provider credentials still
need server configuration before live use.

`V3ThinClientService.verifyPassport` owns NFC scan, local chip trust checks,
challenge acquisition, local proof creation and anonymous proof submission.
Pages receive progress stages only. The initiating session is checked between
async stages, and a dismissed/superseded flow cannot submit under another login.
No raw MRZ, birth date, document number, chip bytes or passport secret is included
in the constructed network payload or written to local storage by this flow.
The existing platform reader/prover and isolated verifier remain authoritative;
synthetic proofs/readers are injected only by tests.

Third-level minimal VCs are retained in secure storage by Core origin and subject
DID. Logout preserves them; a different account cannot load them. Incoming
credentials must match that account and the minimal claim allowlist; raw identity
claims are rejected without rewriting the signed credential. A local wallet
write failure is reported separately from successful server qualification.
Export/external-presentation UI remains Later. Ordinary API calls never load or
present the wallet.

## Constitution Review

Reviewed against the engineering constitution (including the December 9 direct
content and qualification-lifetime decisions) and its current compliance review.
This review covers the native changes, not blanket system compliance.

1. **Custody and trust:** existing `hosted_custody` is explicit; native writes
   reject self-custody accounts rather than converting them. Tiers retain wire
   values 0/1/2; only 2 means verified human.
2. **Data leaving the device:** explicitly published content and disclosed draft
   handoff payloads use Core. Passport sends a challenge-bound proof and allowed
   nationality claim. Legacy private storage is not uploaded or migrated.
3. **Minimum claims:** decisions use current server tier/attributes. Everyday
   publication does not submit a portable credential or raw identity evidence.
4. **Sensitive data:** the new NFC orchestration keeps raw chip/access data in
   memory and the wallet rejects raw identity fields. Existing email/SMS/OAuth
   exchange endpoints are retained; their server-side forwarding/redaction and
   retention guarantees are not independently re-audited by this client change.
5. **Integrity/ranking/access:** existing integrity gates remain required. Reads
   send explicit sort/tier filters; server reason codes remain available.
   Server access/moderation/audit policy is unchanged and remains authoritative.
6. **Deduplication:** no new client nullifier is created or persisted. Proof and
   duplicate resolution remain in the existing isolated verification boundary;
   account transfer is not enabled automatically.
7. **Browsing/exit:** public browsing requires no login. Existing local credentials
   and private data are preserved; export is Later per the product decision.
8. **External hosts:** the V3 root uses one Core origin for all clients. Legacy
   AppView overrides and federation/host-selection workflows are not activated.

## Validation

- Targeted native lifecycle, V3 widget/verification, shared read client, legacy
  WebAuthn bridge and release configuration suites: **48 tests passed**.
- Dart analysis of the changed native services/screens/config and new lifecycle
  tests: **no issues**.
- Full App suite was attempted: it reached 887 passing tests and 11 failing
  entries before a legacy test stall; the stalled run was stopped. All 11
  substantive failures were reproduced on pre-change commit `3b5b0e97` in a
  separate checkout (using the same native Rust library for Messenger):
  `ops_dispatch_service`, `recovery_approval_service`, `elix_content_sharing`,
  `i18n_compose_path`, `reaction_bar` (2), `reply_local_feedback` (2),
  `guest_browse`, `content_detail_engagement`, and `messenger_e2e_harness`.
  The baseline sharing suite also stalled. These existing failures are not
  evidence of a clean full-suite run and are not hidden by changing legacy tests.
- Production-config iOS simulator build was attempted but could not complete:
  Xcode could not access its SwiftPM/Clang caches in this restricted environment,
  and CoreSimulatorService was unavailable. No native build/distribution success
  is claimed.

Native device attestation, real OAuth consent and physical passport NFC require
configured providers and supported hardware; mock-based tests do not establish
those. No store release was performed.
