# ansible_issuer (Go) — Credential Issuer

Issues W3C Verifiable Credentials (Data Integrity `eddsa-jcs-2022`) for Tris-Aura:
humanity credentials (passport NFC, direct TP07 NFC/ZK, TW provider,
MobileMoica RP) and email
contactability credentials. Serves the issuer `did:web` document so external
verifiers can resolve the signing key.

Humanity credentials carry signed assurance dimensions rather than a single
undifferentiated result: `humanAssurance`, `uniquenessAssurance`, and the
coarse `verificationMethodClass`. Current passport NFC and Taiwan
natural-person paths issue `verified` + `strong`; phone or email control never
counts as human assurance. Raw identity and duplicate-prevention commitments
remain issuer-local and are not included in the VC.

## Prerequisites

- Go ≥ 1.25 (see `go.mod`)
- PostgreSQL (only for `DATABASE_URL` mode; not needed for mock/file mode)

## Local development

```bash
cd ansible_issuer/go

# Mock mode — no DB, no real provider; contract/mock verifiers, in-memory stores.
MOCK_MODE=true \
ISSUER_DID=did:web:issuer.localhost \
ISSUER_URL=http://localhost:4002 \
ISSUER_PRIVATE_KEY_HEX=$(openssl rand -hex 32) \
SUBJECT_COMMITMENT_PEPPER=$(openssl rand -hex 32) \
go run ./cmd/server
# listens on :4002 (PORT overrides)
```

### Tests

```bash
go build ./...
go vet ./...
go test ./...                      # unit tests (Postgres-backed tests skip)

# Include the Postgres store tests:
createdb ansible_issuer_test
ISSUER_TEST_DATABASE_URL="postgres://$USER@localhost:5432/ansible_issuer_test" go test ./...
```

## Environment variables

**Core (required outside mock mode):**

| Var | Purpose |
|---|---|
| `ISSUER_DID` | Issuer DID, e.g. `did:web:issuer.elix.cool` |
| `ISSUER_URL` | Public base URL (used in VC IDs) |
| `ISSUER_PRIVATE_KEY_HEX` | Ed25519 seed (32-byte hex), permitted only for local/non-production development. |
| `ISSUER_KMS_KEY_VERSION` | Required in production: versioned Cloud KMS `EC_SIGN_ED25519` key. Its private material is non-exportable; Cloud KMS currently provides this algorithm with software protection rather than HSM protection. |
| `SUBJECT_COMMITMENT_PEPPER` | HMAC pepper for subject commitments |
| `PORT` | HTTP port (default `4002`; the image sets `8080`) |
| `VC_TTL_DAYS`, `OTP_TTL_SECONDS` | Credential / OTP TTLs |
| `MOCK_MODE` | `true` for local/dev only |
| `ELIX_CORE_API_URL` | Core base URL for V3 qualification invalidations. HTTPS required except localhost development. |
| `VERIFICATION_EVENTS_TOKEN` | Dedicated shared Bearer secret (at least 32 bytes), also configured on Core. |

V3 admin `POST /api/v3/verify/nullifiers/revoke` accepts `action: revoke` or
`suspend`. It invalidates the account's source qualification on Core before
acknowledging the issuer status change. Missing configuration or failed delivery
returns `503`; retry the same request after recovery. A failure after Core has
accepted the invalidation can temporarily deny access until the retry completes.
The callback contains only account DID, source, and status, never the nullifier.
Direct database edits and V1 credential-status changes do not invoke this callback.

Passport completion forwards the validity of issuer-created Silent Wallet
credentials as `expires_at` and `attribute_expires_at`. These are server-derived
timestamps; ordinary login neither reissues these credentials nor extends them.

**Durable storage** — set `DATABASE_URL` to use PostgreSQL (personhood +
provider session stores → horizontally scalable). Otherwise file-backed
(single instance): `PERSONHOOD_BINDING_STORE_PATH`, `TW_PROVIDER_SESSION_STORE_PATH`,
`MOBILEMOICA_SESSION_STORE_PATH`.

**TW provider / MobileMoica:** see
[`../../docs/deployment/tw_provider_issuer_deployment.md`](../../docs/deployment/tw_provider_issuer_deployment.md)
for `TW_PROVIDER_*` and `MOBILEMOICA_*`. Note: `production` adapter mode fails
closed until the real provider integration lands.

**MyData government envelope evidence (fail-closed):**

| Var | Purpose |
|---|---|
| `MYDATA_TRUST_ANCHORS_PEM` | Path to the operator-reviewed PEM trust-anchor bundle for MyData DP signing certificates. No system-wide trust fallback is used. |
| `MYDATA_CRL_FILES` | Comma-separated paths to current PEM CRLs. A fresh, issuer-matched, signature-valid CRL is mandatory. |
| `DERIVED_DID_RESOLVER_URL` | Relay base URL used only to resolve the holder DID key and verify the evidence-session signature. Falls back to `PASSPORT_DID_RESOLVER_URL` when set. |

All three inputs are required before `/api/v1/vc/derived/challenges` and
`/api/v1/vc/derived/evidence` become available. The evidence endpoint accepts
only a complete, already-decrypted MyData DP ZIP containing
`META-INFO/manifest.xml`, `manifest.sha256withrsa`, and `certificate.cer`.
Ordinary personal-download ZIP/PDF files without that envelope are rejected.
The uploaded ZIP is size/expansion bounded, verified in memory, zeroed after
the request, and is not persisted or included in application logs.

**Direct TP07 natural-person-card NFC/ZK (fail-closed):**

| Var | Purpose |
|---|---|
| `NATURAL_PERSON_CARD_VERIFIER_URL` | Pinned private verifier runtime. Without it the routes return `503`. |
| `NATURAL_PERSON_CARD_VERIFIER_AUDIENCE` | Optional workload-identity audience; defaults to the verifier URL. |
| `NATURAL_PERSON_CARD_DID_RESOLVER_URL` | Relay base URL used only to resolve and verify the holder DID key. |
| `NATURAL_PERSON_CARD_CIRCUIT_VERSION` | Audited TP07 circuit manifest version. |
| `NATURAL_PERSON_CARD_VERIFICATION_KEY_HASH` | Pinned `sha256:` digest of the verification key. |
| `NATURAL_PERSON_CARD_REVOCATION_ROOT` | Current anchored `sha256:` revocation root bound into the challenge/proof. |
| `NATURAL_PERSON_CARD_REVOCATION_MAX_AGE_SECONDS` | Maximum verifier-confirmed revocation age (default 86400). |

These routes never accept `national_id`, legal-name, certificate, card-signature,
PIN, or APDU fields. MobileMoica remains a separate explicit-disclosure
fallback; it is not invoked automatically.

## Endpoints

- `GET /healthz` — liveness
- `GET /readyz` — `200` when the TW provider flow is configured, else `503`
- `GET /metrics` — Prometheus metrics (see below)
- `GET /.well-known/did.json` — issuer DID document (Multikey)
- `POST /api/v1/vc/*` — issuance flows (email, passport, TW, MobileMoica)
- `POST /api/v1/vc/derived/challenges` — five-minute holder/evidence binding
- `POST /api/v1/vc/derived/evidence` — one-attempt, holder-signed MyData envelope verification
- `POST /api/v1/vc/natural-person-card/challenges` — DID/circuit/revocation-bound TP07 challenge
- `POST /api/v1/vc/natural-person-card/issue` — strict proof-only TP07 issuance

## Metrics

Prometheus metrics are exposed at `GET /metrics` (plain text). The registry is a
dependency-free counter set (`internal/metrics`) held on the API handler;
`Register` wraps every endpoint with request + error counting. Series:

| Metric | Type | Labels | Source |
|---|---|---|---|
| `issuer_requests_total` | counter | `endpoint` | every wrapped HTTP endpoint |
| `issuer_credentials_issued_total` | counter | `type` (`email`/`passport`/`mobilemoica_humanity`/`natural_person_card_zkp`) | successful issuance |
| `issuer_errors_total` | counter | `endpoint` | handler responses with status ≥ 400 |

## Docker

```bash
docker build -t ansible-issuer ansible_issuer/go
docker run -p 8080:8080 -e MOCK_MODE=true -e ISSUER_DID=... -e ISSUER_URL=... \
  -e ISSUER_PRIVATE_KEY_HEX=... -e SUBJECT_COMMITMENT_PEPPER=... ansible-issuer
```

## Deploy

Full Cloud Run runbook: [`../../docs/deployment/cloud_run_deploy.md`](../../docs/deployment/cloud_run_deploy.md)
(§7 Issuer). Scaling flags: [`../../docs/deployment/scaling_operations.md`](../../docs/deployment/scaling_operations.md).
