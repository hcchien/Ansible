# Taiwan Government Credentials in Elix

> Status: implementation specification
> Date: 2026-08-31
> Scope: Elix Flutter Wallet, local storage, Tris-Aura Issuer, MobileMoica/TW
> FidO, TWDIW OID4VCI/OID4VP, and MyData source documents
> Upstream reference: `bonds-tw/backupTW-iOS` at
> `413c827487624bcb5b0bdb93b1560910c2713f75` (Apache-2.0)

## Outcome

Elix will support Taiwan government credentials without turning raw legal
identity into an Elix account identifier or a public profile attribute. The
integration has four separately shippable parts:

1. receive, verify, hold, inspect, present, and delete external TWDIW
   credentials;
2. import and protect user-selected MyData source documents in a local vault;
3. derive only purpose-specific, minimal Elix credentials with explicit source
   assurance; and
4. finish the production MobileMoica/TW FidO and ZK path without embedding
   service secrets or weakening offline verification.

The parts share a Wallet surface but do not share one data model. An external
government credential, a raw source document, and an Elix minimal credential
make different trust claims and must remain distinguishable in storage, UI,
presentation, deletion, and diagnostics.

The MyData path also follows bonds-tw decision D-04: a claim about imported
data and a claim that a person controlled a government-backed authenticator and
approved an action are two credentials, not two fields merged into one
credential. A holder signature over imported data proves submission and
consent; it does not turn those data values into government-attested facts.

## Non-goals

- Do not copy the upstream UIKit application or introduce a second root Wallet
  or account DID.
- Do not convert a complete MyData document into a first-party Elix credential.
- Do not publish raw external credentials, credential identifiers, holder keys,
  MyData files, or source claims to Relay, AppView, federation, analytics, or
  crash reporting.
- Do not use `moda_dw` as an asserted Elix application identity. A protocol
  compatibility value required by the deployed token endpoint must be isolated,
  labelled, and replaceable when TWDIW supplies a third-party wallet contract.
- Do not treat a self-signed or cardholder-signed transcription of a MyData file
  as government attestation of the transcribed values.
- Do not enable sensitive issuance on reduced-trust desktop platforms.

## Trust and data model

### External government credential

An external credential retains the exact issuer-signed wire representation.
TWDIW credentials are currently a VCDM-shaped SD-JWT even when issuer metadata
labels them `jwt_vc_json`. Elix stores the compact token and disclosures as an
opaque local payload, plus non-sensitive indexing metadata:

- local credential ID;
- source system (`twdiw`);
- issuer DID;
- per-credential holder DID/public-key thumbprint;
- opaque credential type;
- validity and local status;
- latest revocation check time/result; and
- a user-facing display name from verified issuer metadata.

Raw disclosure values are not copied into the Drift index. They are decrypted
only when the user opens the credential or approves a presentation.

Every external credential gets a separate non-exportable P-256 key. The key
alias is scoped by a random local credential key ID, not by a legal identifier,
issuer name, or credential type. Failed collection removes the unused key.

### MyData source document

A MyData file is a source artifact, not a VC. It lives in an application-support
vault excluded from platform backup. Each entry contains:

- a locally generated document ID and a non-sensitive document-kind slug;
- acquisition and last-verified timestamps;
- media type, byte count, and SHA-256 fingerprint;
- the protected original bytes; and
- local parsing/signature-verification status without extracted personal values.

The index must never contain a server-supplied filename, download URL/query,
national ID, legal name, date of birth, address, income, health, household, or
property value. Temporary download and extraction directories are protected,
excluded from backup, use app-generated names, reject unsafe archive paths, and
are purged on success, error, cancellation, background termination, and next
entry.

### Elix-derived credential

A first-party derived VC contains only the minimum boolean or coarse claim
needed by a named purpose, such as:

- `AgeOver18Credential` with `ageOver18: true`;
- `NationalityCredential` with a normalized jurisdiction code; or
- a future threshold predicate whose verifier and purpose have been specified.

The Issuer verifies source evidence inside its private boundary, issues the
minimal claim to a holder-controlled key, records only the existing private
domain-separated duplicate-prevention commitment when personhood uniqueness is
required, and discards raw evidence according to the source-specific retention
rule. Derived credentials use the existing `TrisAuraCredential` model and are
the only credentials eligible for explicit public-profile badges.

### D-04 composed credential pair

When Elix needs both a MyData-derived fact and proof that the presenter
controlled a TW FidO/MOICA authenticator, it creates and verifies a composed
pair:

1. A **data credential** contains only the purpose-specific field or predicate
   derived from the selected MyData source. Its assurance is explicit:
   `holder_imported_unsigned` for an ordinary personal download, or
   `government_envelope_verified` only after an independently verifiable
   document envelope succeeds. The unsigned form MUST NOT be labelled as a
   government-issued or government-verified credential and MUST NOT raise an
   Elix trust tier by itself.
2. A **person-and-intent credential** records the separately verified TW
   FidO/MOICA possession and consent ceremony. It contains no copied MyData
   fields and makes no claim that the MyData values were signed by government.

Both credentials bind to the same holder public key so a verifier can establish
that one presenter controls the pair. That key is a fresh, non-exportable P-256
key scoped to this pair. It is not the Elix account key, the global Wallet key,
or a key reused by another data/person pair. A random local binding-group ID may
associate the records inside encrypted storage, but it is not a credential
claim and is not sent to an ordinary verifier.

Each credential retains its own issuer, proof, status, validity, and trust root.
A verifier MUST validate both credentials independently and then compare their
holder binding; possession of one MUST NOT imply the validity of the other.
Presentation uses one holder-signed VP containing the user-approved members of
the pair and only the selected disclosures. If MyData later supplies a
document-level signature, Elix replaces or reissues only the data credential
under the stronger trust root; the person-and-intent credential and Wallet
presentation contract remain unchanged.

This pairing rule applies to the Elix MyData plus TW FidO/MOICA composition. A
real TWDIW credential such as a government-issued driving-licence card remains
an external government credential in its original issuer-signed wire form and
is not artificially split into this pair.

## Part 1: TWDIW external credential Wallet

### Protocol components

Implement in pure Dart where possible:

- `jwk_jcs-pub` (`0xEB51`) did:key decoding and canonical encoding;
- tolerant decoding of non-canonical holder JWK JSON, while all Elix-generated
  encodings remain canonical;
- credential-offer parsing for by-value and by-reference offers;
- issuer authorization before contacting any offer URL;
- OID4VCI pre-authorized-code flow with same-origin endpoint enforcement;
- ES256 proof of possession using a per-credential hardware key;
- TWDIW VCDM/SD-JWT parsing, issuer-DID signature verification, digest checking,
  and holder-key binding;
- online trust-list and on-chain consistency policy, fail-closed before token or
  credential requests;
- explicit status-list states: active, revoked, expired, unchecked, stale, and
  unavailable; and
- OID4VP consent and holder-bound presentation using only selected disclosures.

Never follow a credential's `jku` to verify the credential signature when its
trusted issuer DID contains the verification key. URLs supplied by QR, offer,
metadata, schema, status, or JWS fields are untrusted. Enforce HTTPS, exact host
matching, response size/time limits, and no redirects to a different origin.

### UI

Wallet groups first-party Elix credentials and external government credentials
separately. An external credential detail screen shows:

- verified issuer and source;
- validity and the exact freshness of the revocation result;
- which claims are held, masked by default;
- what the credential can and cannot prove; and
- presentation history without nonce, claim value, or stable verifier tracking.

External credentials never expose a public-profile toggle. Delete removes the
Wallet index, protected payload, presentation history, cached status material,
and scoped holder key after a second confirmation. Issuer revocation remains a
separate operation and the dialog states that distinction.

### Part 1 acceptance

- Fixed vectors cover DID/JWK encoding, ES256 verification, SD-JWT disclosure
  digest validation, unexpected algorithms/types, added disclosures, tampering,
  holder-key mismatch, endpoint-origin mismatch, and expired credentials.
- No request leaves the device before issuer authorization succeeds.
- A failed collection leaves neither credential data nor holder key.
- A stored government credential cannot enter public profile serialization.
- Delete removes both metadata and protected payload.
- One current official offer is exercised on a real supported phone, with no
  personal payload included in test artifacts, screenshots, or logs.

## Part 2: MyData local vault

### Supported initial document kinds

The initial registry covers income, labor insurance, health insurance, health
premium payments, tax-payment certificate, labor-pension contributions,
property record, and household registration. Registry paths are configuration,
not proof that every current download has the same media type or archive shape.

### Import rules

- The user starts each import and completes MyData's own identity and consent
  ceremony in a mobile system web view.
- Elix intercepts only an explicit attachment download from the allowed MyData
  origin.
- The original remains local and is never automatically parsed into an Elix VC.
- PDF and ZIP preview is allowed only after media sniffing, archive traversal
  checks, entry count/size limits, and local fingerprint verification.
- Re-import atomically replaces one document-kind entry only after the new file
  is complete and verified.
- One-item delete and erase-all are idempotent and remove original, metadata,
  preview cache, and temporary files.

### Part 2 acceptance

- Unit tests cover protected-directory settings, backup exclusion, generated
  filenames, ZIP traversal, compression/size limits, partial downloads, atomic
  replacement, restart inventory, integrity mismatch, one-item deletion, and
  erase-all.
- A real-account compatibility matrix records only document kind, media type,
  extension, archive shape, preview support, and signature-envelope result.
- No real document, source filename, session value, or personal fixture enters
  the repository.

## Part 3: Minimal Elix-derived credentials

### Initial credential catalog

The first MyData-derived catalog is deliberately small and driven by an Elix
use case rather than by every document MyData happens to expose:

- `AgeOver18Credential`, derived from the minimum required personal household
  registration data;
- `HouseholdRegistrationCredential`, limited to the explicitly requested
  registration predicate or jurisdiction;
- `TaiwanLawyerQualificationCredential`, which means that the holder has the
  Ministry of Justice qualification represented by the source dataset. It MUST
  NOT be labelled as current legal practice unless a separate current-practice
  source and status policy have been approved;
- `HealthcareProfessionalRegistrationCredential`, limited to the professional
  category, specialty when explicitly requested, current registration state,
  and licence validity represented by the source dataset. It MUST NOT disclose
  continuing-education scores or practice institution by default; and
- `TeacherQualificationCredential`, which means that the holder has the
  teacher qualification represented by the source certificate. It MUST NOT be
  labelled as current teaching employment without a separate employment
  source.

The following document families are explicitly deferred and MUST NOT appear in
the first credential catalog, MyData SP required-document configuration, or
production parser allow-list:

- land-agent and real-estate-appraiser records;
- radiation-protection and environmental professional certificates;
- examination-passing and training-completion electronic certificates;
- amateur-radio operator licences;
- tour-guide and tour-manager practice licences; and
- professional-engineer certificates.

Adding any deferred family requires a named verifier use case, an exact
qualification/license/registration semantic, a freshness and status policy,
selective-disclosure fields, and a new constitution review.

### Evidence exchange

The app requests a one-time Issuer challenge naming the requested derived claim,
source kind, holder DID/key, audience, expiry, and consent version. Source
evidence is presented over an authenticated, bounded session. The Issuer checks
the original issuer signature or approved source proof, holder binding,
freshness, revocation, and requested predicate before issuing an ordinary Elix
VC.

The Issuer never accepts an app-produced boolean as evidence. For a raw MyData
document without independently verifiable government signature, issuance under
a government-derived trust policy remains unavailable until an approved
verification mechanism exists. User/device signatures establish who submitted
a transcription; they do not upgrade it into government-attested data.

An ordinary unsigned MyData download MAY back a local or explicitly
holder-imported data credential only when its `holder_imported_unsigned`
assurance is visible and enforced. It cannot use the government-derived
issuance policy, public badge path, verified-human tier, or any policy that
requires government-authenticated source data. Pairing it with a valid
person-and-intent credential proves common holder control, not government
authenticity of the imported fields.

### Part 3 acceptance

- The request declares exactly one purpose and minimum claim.
- Disallowed raw fields are rejected recursively before issuance and again by
  the Wallet parser.
- Wrong issuer, wrong holder key, stale/revoked source, changed challenge,
  replay, and unsupported source fail closed.
- Data and person-and-intent credentials have distinct types and proofs, bind
  to the same pair-scoped holder key, and fail independently.
- A pair with different holder keys is rejected, and an unsigned data
  credential never inherits the assurance level of its person credential.
- Public-profile publication is a separate explicit action and serializes only
  the approved minimal badge.

## Part 4: Direct TP07 NFC/ZK path and MobileMoica fallback

The primary privacy-preserving path is a direct mobile ceremony. Elix requests
an Issuer challenge, the phone reads a TP07 natural-person certificate card over
NFC, the card signs the bounded ceremony, and a reviewed device-local prover
creates a ZK proof. The Issuer receives the proof and holder-DID signature, not
the national ID, legal name, certificate, card signature, PIN, or APDU trace.
The issued VC contains only the minimum humanity assertion and assurance
metadata.

The proof public signals bind all of the following:

- the single-use Issuer challenge, holder DID, audience, and verifier scope;
- the pinned circuit and verification-key versions;
- an anchored, freshness-bounded revocation root; and
- a verifier-scoped, non-reversible personhood value.

The cross-method duplicate input MUST be produced through an approved keyed
OPRF or government ICS pseudonymization contract. A plain hash of a Taiwan
national ID is enumerable and MUST NOT be used as that value. Until the direct
card path and MobileMoica fallback can produce the same approved canonical
input, cross-method uniqueness is an unresolved production gate and the new
path remains disabled.

TP07 certificate possession establishes control of a valid government
certificate and may support the minimum humanity credential. It does not by
itself prove age or nationality. Those claims require an independently verified
TWDIW or MyData source under Parts 1–3.

MobileMoica/TW FidO APP-to-APP remains an explicit-disclosure compatibility
fallback because its relying-party ticket protocol currently requires the
service backend to submit `id_num`. It keeps separate UI copy, endpoints, and
consent; it MUST NOT be described as the direct NFC/ZK flow. Service credentials
stay in the Issuer boundary, and the existing production broker rules continue
to apply:

- service credentials live only in regional secret management;
- the app receives an opaque, short-lived session and fixed signing intent;
- App Attest on iOS and an approved Android integrity binding protect the app
  installation without becoming the user's identity;
- start is idempotent and is never automatically repeated after an unknown
  result; poll is retryable and bound to the same installation;
- returned certificate/signature material is verified again by the app against
  pinned trust anchors before use;
- the fallback never silently substitutes for a failed direct-card proof; and
- offline verification stays available when the signing broker is unavailable.

`signatureMaterialIsReplayable` remains a visible limitation until the
government signing protocol itself covers a verifier-selected challenge.
Backend deployment does not justify removing that caveat.

### Part 4 acceptance

- Direct-card challenge and issue schemas reject raw national ID, legal name,
  certificate, card signature, PIN, and APDU fields.
- Missing native TP07 support, circuit artifacts, verification keys, current
  revocation roots, or verifier configuration fails closed and leaves the
  MobileMoica fallback as a separate user choice.
- Release builds contain no provider secret, dropped-secret filename, DEBUG
  provider path, or arbitrary signing intent.
- Development attestation is rejected by production and production state is
  regionally isolated.
- Replay, counter rollback, cross-device session, body conflict, timeout,
  unknown result, provider outage, secret rotation, and emergency disable are
  tested.
- ZK verification rejects wrong/replayed challenge, wrong verifier scope,
  mismatched public signals, and stale/unanchored revocation root.
- A reviewed keyed OPRF or ICS contract demonstrates cross-renewal and
  cross-method duplicate detection without disclosing an enumerable national-ID
  hash.
- A TestFlight/production-like build completes the supported ceremonies on real
  devices; simulator and unit tests do not substitute for this gate.

## Platform policy

- iOS and Android are the collection, presentation, MyData, MobileMoica, and ZK
  targets.
- macOS may inspect and verify locally held external credentials only after the
  same non-exportable key and protected-storage guarantees are available.
- Windows and Linux reduced-trust mode may inspect public verification material,
  but cannot import raw MyData documents, create external holder keys, issue
  derived credentials, or run MobileMoica/ZK ceremonies.
- Web never receives local source documents or holder private keys. It may
  initiate an OID4VP request that the mobile Wallet approves.

## Constitution Review

1. **User-controlled identity/credential:** external credentials use a distinct
   per-credential hardware key. A D-04 data/person pair shares one fresh
   pair-scoped hardware key and never reuses the account or global Wallet key.
   Neither becomes the account root identity.
2. **Data leaving the device:** only a user-approved OID4VCI/OID4VP or derived
   issuance ceremony sends data. UI must list the exact claims and recipient.
3. **Minimum claim:** first-party VCs contain only a boolean/coarse predicate
   required by the declared purpose. Raw documents remain source artifacts.
4. **Raw identity exclusion:** raw legal identity, provider assertions, document
   bytes, private keys, biometric data, and duplicate commitments are excluded
   from Elix credentials, logs, Relay, AppView, and federation payloads.
5. **Trust-tier changes:** only a valid, non-revoked Elix-derived credential
   whose source assurance satisfies the requested policy may change a trust
   tier, with the existing explicit assurance reason. A
   `holder_imported_unsigned` data credential and merely storing an external
   credential change nothing.
6. **Duplicate prevention:** when required, the Issuer uses the existing keyed,
   domain-separated private commitment. It is never in a VC or presentation.
7. **Exit/revocation/deletion:** users can delete local artifacts and scoped
   keys, decline presentation, remove a public badge, and stay on the basic
   identity path. Local deletion and issuer revocation are distinguished.
8. **External dependency:** TWDIW/MyData are external systems. Their current
   trust/freshness state and unavailable/unknown status remain visible and fail
   closed where a security decision depends on them.

The design complies with the constitution only under these constraints. A
direct port that makes a full MyData identity record into a normal Elix VC,
reuses a stable Wallet/account key across government credentials, automatically
syncs documents, or treats unchecked revocation as active conflicts with Base
Rules 1–3 and must not be implemented.

The current compliance review's remaining hardware-custody gaps still apply.
This feature must not be used to claim repository-wide constitution compliance.

## Licensing and provenance

Ported algorithms, test vectors, comments, or structure derived from
`bonds-tw/backupTW-iOS` must retain an Apache-2.0 copy, upstream provenance, and
prominent modification notices. Elix-specific integration code may remain MIT,
but Apache-derived files must not be presented as clean-room MIT-only work.
