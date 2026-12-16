# Elix V3 Cloud Run

Project: `elix-498805`; region: `asia-east1`.
The authoritative service mapping is `scripts/gcp/v3-services.json`.

| Component | Development (`main`) | Production (`prod`) |
| --- | --- | --- |
| Core (reads, CRUD, signing, sessions) | ansible-relay-dev | ansible-relay-prod |
| Frontend | ansible-web | ansible-web-prod |
| Issuer (identity qualification) | issuer-dev | issuer-prod |
| Private NFC proof verifier | ansible-zkpassport-verifier-dev | ansible-zkpassport-verifier-prod |

No separate AppView or Op projection is needed for hosted V3 content. Frontend
`RELAY_BASE_URL` and the compatibility setting `APPVIEW_URL` both target Core.
Existing domains, IAM policies, issuer signing keys, hosted custody master keys,
and APNs configuration are preserved. Both environments share a Cloud SQL
instance named `elix-dev`, but use separate database secrets. Its name is not a
reason to move production data.

Each component's Cloud Build configuration tests, builds and pushes an image
identified by `$BUILD_ID`, then calls `scripts/gcp/v3_deploy.py`. The script
rejects mismatches between project, environment and service. Checked-in trigger
configurations are under `scripts/gcp/triggers`; triggers are in `global`.
Changes to shared deployment scripts trigger all four components.

Core is switched to an HTTP-only maintenance revision before migrations. It
returns 503 with Retry-After for all application routes while `/health` remains
available. The migration snapshots hosted Op content, preserving original
signatures, and installs a database guard against subsequent hosted Op inserts.
The migration uses the matching environment's existing job and database secret.
On failure, leave Core in maintenance and fix forward; do not restore an Op-only
writer after cutover. For a later data-only cleanup that fully rolls back, a
previously verified V3 revision can temporarily resume traffic while the cleanup
is corrected; first confirm no partial database change occurred. Before returning traffic, the candidate revision must pass
`/health` (direct content storage) and `/readyz` (database). Frontend deployment
waits for a healthy direct-content Core. Other services also deploy a candidate
before moving traffic. Issuer DID-document and frontend homepage candidates receive HTTP checks.
Private verifier candidates rely on Cloud Run startup readiness and retain IAM.
The Web build tests its packaged `/health` response before publishing the image.
After traffic moves, Cloud Build checks the service URL for the Web-specific
JSON response. A failed post-deployment check fails the build without rolling
back traffic. Use `/health` on Cloud Run because `/healthz` can be reserved.

Core and issuer are capped at one instance while integrity challenges, OAuth
state and some rate limit state remain process-local. Shared durable state is a
prerequisite for horizontal scaling. Verifier stays private, with only the
corresponding issuer service account as invoker. Issuer uses a metadata ID token
with the verifier's canonical service URL as audience.

`v3_provision_events.py` creates missing per-environment callback credentials and
grants Secret Manager access to Core and issuer. It never rotates existing
secrets. Core uses `VERIFICATION_SERVICE_URL` and `VERIFICATION_SERVICE_TOKEN` to
call issuer. Issuer uses `ELIX_CORE_API_URL` and `VERIFICATION_EVENTS_TOKEN` to
report qualification invalidation. Ordinary login reuses still-valid server-held
qualifications; it does not request a fresh mobile VC each time.

Google/GitHub OAuth has not been provisioned. Web integrity uses Google
Cloud reCAPTCHA Enterprise (deployed 2026-12-10), replacing Turnstile. The
production SCORE key validates `elix.cool` and its subdomains; the API is enabled
and the Core service account has `roles/recaptchaenterprise.agent`. Keep
`CLIENT_INTEGRITY_ENABLED=true` and `MOCK_MODE=false`.

Set `RECAPTCHA_SITE_KEY` on both Core and frontend. Core also requires
`RECAPTCHA_PROJECT_ID=elix-498805`,
`RECAPTCHA_ALLOWED_HOSTNAMES=elix.cool,www.elix.cool` and
`RECAPTCHA_MIN_SCORE=0.5`. These are public configuration; authentication uses
Core's attached Cloud Run identity, without a static secret key. Production
health, login options, mode switching and live rejection of invalid proofs are
verified. User-controlled Passkey authentication remains to be checked; see
`docs/reviews/2026-12-10-web-passkey-login.md` for release evidence and limits.
ActivityPub delivery remains disabled in the V3 deployment.

Native iOS registration/login also requires Core's
`APPLE_APP_ATTEST_APP_ID=K3X2X4CL3H.com.reviz.elix` and
`APPLE_APP_ATTEST_ROOT_CA_DER_B64` (base64 of the DER certificate, not PEM text).
Use the Apple App Attestation Root CA published at
`https://www.apple.com/certificateauthority/Apple_App_Attestation_Root_CA.pem`;
its DER SHA-256 is
`1cb9823ba28ba6ad2d33a006941de2ae4f513ef1d4e831b9f7e0fa7b6242c932`.
The App ID matches Elix's distribution identity and the 1.0.17 (2026121001)
archive signing team/bundle ID. TestFlight uses production App Attest; keep
development attestation and integrity bypass disabled. These public trust
settings are separate from reCAPTCHA and require no private Apple API key.

Manual deployment uses the same pipeline (run Core before frontend):

```sh
python3 scripts/gcp/v3_provision_events.py
scripts/gcp/deploy.sh --project elix-498805 --environment dev relay
scripts/gcp/deploy.sh --project elix-498805 --environment dev issuer
scripts/gcp/deploy.sh --project elix-498805 --environment dev verifier
scripts/gcp/deploy.sh --project elix-498805 --environment dev frontend
```

Do not run overlapping deployments of the same component/environment. The
migration execution check rejects an already-running job but is not an atomic
deployment lock. Review build completion and revision traffic after each release.

## Demo data and browser language

Production and development runtimes do not automatically create a General board.
`ELIX_DEMO_SEED_ENABLED` defaults to false outside the test environment; the
explicit V3 fixture seeder also refuses to run unless this flag is enabled.
Enable it only for an intentionally disposable demo environment. Explicit
`forum_host_seed_boards` application configuration remains supported.

Migration `20261209000008` removes the six launch fixture threads and their six
boards using the reserved author, exact entity IDs and board creation intent
records, plus the untouched General default board. Accounts and qualifications
are preserved. Historical moderation reports are retained verbatim even after
their empty default board is removed. The migration aborts if non-demo content
or other activity references a selected board or thread; do not bypass that guard by broadening deletions.
The down migration does not recreate deleted fixtures. Take a database backup
before deploying this migration.

The web locale uses a supported `?lang` override, then a supported stored choice,
then the browser's ordered `navigator.languages` preferences. The fallback is
Traditional Chinese (`zh-Hant`). Initial HTML follows `?lang` or the weighted
`Accept-Language` header, so its language attribute is no longer fixed to English.
