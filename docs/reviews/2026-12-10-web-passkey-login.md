# Web Passkey login repair and GCP reCAPTCHA

## Observed failure

The production form did not switch from Create account to Sign in because
`loginStateForRender()` discarded `v3Mode` and `v3Submitting`. The form also
submitted the literal `web-direct` instead of a genuine integrity token.
The public key was absent from server runtime configuration, and the provider
was not connected to the UI.

## Implementation

- Preserve login mode, pending state and handle; prevent duplicate submissions,
  display errors, and allow retry after cancellation.
- Replace Cloudflare Turnstile with Google Cloud reCAPTCHA Enterprise, per the
  2026-12-10 product decision. Load the SDK on action, prepare before WebAuthn,
  and obtain a fresh token after the Passkey ceremony.
- Server-side assessments use the attached Cloud Run identity. Require valid
  tokens, exact hostname/action, creation age at most 120 seconds (at most
  5 seconds future skew), and a numeric risk score at least 0.5. Fail closed on
  missing configuration, metadata/API failures or malformed assessments.
- Supply only opaque token, site key and expected action in the assessment
  request. Never log token, service access token or assessment body.
- Expose the public key through runtime config and permit Google's required
  script/frame/connect paths in CSP. Add a visible security notice and update
  all eight privacy-policy translations.

## GCP configuration deployed

Project: `elix-498805`. API: `recaptchaenterprise.googleapis.com`.
Production SCORE key: allow `elix.cool` and `www.elix.cool`; no test key.
Core attached identity has `recaptchaenterprise.assessments.create`, supplied
by `roles/recaptchaenterprise.agent`, granted with explicit user approval.

| Service | Variable | Value |
| --- | --- | --- |
| Core and frontend | `RECAPTCHA_SITE_KEY` | Production public site key |
| Core | `RECAPTCHA_PROJECT_ID` | `elix-498805` |
| Core | `RECAPTCHA_ALLOWED_HOSTNAMES` | `elix.cool,www.elix.cool` |
| Core | `RECAPTCHA_MIN_SCORE` | `0.5` |

Keep `CLIENT_INTEGRITY_ENABLED=true`. No Cloudflare secret or service-account
key file is needed. Build and test Core before frontend; inspect candidate
health/ready checks before shifting traffic. Existing OAuth setup is separate.

## Constitution Review

Read the constitution and current compliance review before editing. The
2026-12-10 provider amendment records the user's choice of reCAPTCHA while
preserving the mandatory integrity gate and native hardware-attestation paths.
The assessment does not grant identity/personhood status or influence ranking.
Public browsing does not request an assessment. Hosted custody is described
accurately in the form; no claim of finished key export is added.
This focused change does not imply full repository constitution compliance.

## Validation and remaining work

- Reproduced the unchanged production mode before repair. Local sandbox blocked
  network-listening tests, so the complete suites ran in Cloud Build.
- Frontend Cloud Build `b8ad05cb-c9dd-4bf9-b1ee-ef00f0358248` succeeded with
  all 40 test files. Final Core build
  `f99d8dfe-465d-42be-8895-eef3fdfc2ef3` passed 549 tests, 0 failures.
- GCP production Web SCORE key `Elix production web` has domain verification
  for `elix.cool` (including subdomains). Public site key:
  `6LfA30MuAAAAADGVGF6iPwzcpNuL2hBbRE29E2TK`.
- With explicit user approval, granted `roles/recaptchaenterprise.agent` to
  `943588706060-compute@developer.gserviceaccount.com` on `elix-498805`.
- Final no-traffic candidate passed health/readiness and live Google assessment
  checks. Unrelated environment settings, secret references and service identity
  matched the prior production configuration.
- Production now serves Core `ansible-relay-prod-00069-nid` and frontend
  `ansible-web-prod-00053-xuz`, each at 100%. Temporary candidate tags removed.
- Public Core `/health` returned `ok`; `/readyz` returned `ready`.
  Public frontend runtime key and Google CSP verified. Login options through
  `https://elix.cool/api/v3/auth/passkey/login/options` returned HTTP 200.
- A malformed token through the public frontend proxy returned HTTP 403 with
  `recaptcha_token_invalid` and no session cookie. Missing proof also returned
  403 in the candidate check. Integrity enforcement remains enabled.
- Browser verified registration-to-login and login-to-registration switching
  on `https://elix.cool/#/login`, visible Google security notice and no console
  errors on load. No production account was created by the agent.
- User-controlled Passkey registration/login and resulting session issuance
  remain to be verified on the user's device. Cancellation/retry and token
  retrieval after WebAuthn are covered by automated tests; successful human
  authentication is not claimed.

References:
- https://docs.cloud.google.com/recaptcha/docs/create-assessment-website
- https://docs.cloud.google.com/recaptcha/docs/instrument-web-pages
- https://docs.cloud.google.com/run/docs/securing/service-identity
- https://developers.google.com/recaptcha/docs/faq

## Release provenance

Build-only source archive SHA-256:
`08a5643f0b603096713a7dd9447a2aea8cf790991cc72d6c7e71909d48f734eb`.
It contains the current frontend, Core, contracts and deployment scripts,
excluding caches, compiled output, dependencies and environment files.
The local HEAD predates earlier deployments, as recorded in the V3 cutover
report; no unrelated workspace changes were reset or committed.
Prior production revisions: Core `ansible-relay-prod-00065-ner`, frontend
`ansible-web-prod-00050-niq`. Source commit labels are removed on the new
candidates because the build is from an explicitly uploaded workspace snapshot.

Deployed immutable image digests:

- Core: `sha256:333b798b852f6d125f8a7e90d158ba891c1c8651e0aba6124aa194b65e81cba6`
- Frontend: `sha256:2a0d0d1e60ea92a0498776d1137ff1599c18d0d852deb470942493ac3d3df3ea`

No Git commit/push or database migration was performed for this repair.

## Production transport diagnosis

The second Core build passed all 549 tests, but the no-traffic candidate returned
503 for a live malformed-token assessment. Health, DB readiness, and unrelated
environment/secret references matched the original service. No traffic switched.

A diagnostic-only execution of the existing runtime job
`ansible-relay-prod-migrate-k949f` overrode its arguments to perform outbound
HTTP checks; it did not invoke the migration function or start application/DB
workers. The attached service account successfully received HTTP 200 with
`tokenProperties.valid=false` and `MALFORMED` over HTTPS/HTTP/1. The otherwise
identical HTTP/2 request returned `Finch.Error{reason: :pool_not_available}`.
No access token was printed or persisted.

The final source therefore defines fixed HTTP/1 pools for metadata and
`https://recaptchaenterprise.googleapis.com`, retaining TLS peer verification
and the APNs HTTP/2 pool. Final `application.ex` SHA-256:
`ff4d8552823bfe34211fe1474624fabeeb1f9bc5e34a8ad6c51d7127cd8f4317`.
Final Core build: `f99d8dfe-465d-42be-8895-eef3fdfc2ef3`.
This final image passed the complete suite and live candidate assessment
check before receiving production traffic. The initial two builds were superseded.

## Existing dependency advisories observed during build

Cloud Build's dependency resolution reported advisories for locked versions of
Bandit, DBConnection, Decimal, Ecto, JOSE, Mint, Plug and Plug.Crypto. This repair
does not change `mix.lock` or resolve those existing package advisories. Some
are marked HIGH by Hex; applicability and upgrades require a separate dependency
review. Successful functional tests do not establish vulnerability remediation.

## Follow-up: asynchronous SDK bootstrap race

The user's first registration attempt displayed the generic site-verification
error before Passkey creation. Browser inspection showed Google's SDK and
reCAPTCHA iframe loaded, but the bootstrap script had been removed by our error
cleanup. No CSP error was observed.

The loader incorrectly required `enterprise.execute` at the bootstrap script's
DOM `load` event. Google installs a `ready` queue first and loads the full SDK
asynchronously. The loader now waits for `enterprise.ready`, then re-reads the
API object before requiring `execute`. Integrity enforcement and the timeout
remain unchanged; no assessment or Passkey operation is bypassed.

The regression test simulates a ready-only bootstrap, delayed SDK replacement,
and concurrent callers. It verifies the initial request remains pending until
SDK readiness, shares one script, and then obtains the expected action token.
Local regression test and `git diff --check` pass. Follow-up frontend build:
`b92cd07a-9060-481e-a12a-cf2b82bb74a0`.

Reference: https://docs.cloud.google.com/recaptcha/docs/api-ref-checkbox-keys

The follow-up build succeeded, including the complete frontend test suite.
Candidate source bytes and runtime public key were verified; environment
settings and service identity matched the prior frontend revision. Revision
`ansible-web-prod-00056-yok` now receives 100% of frontend traffic. Temporary
candidate tag removed. Final image:
`sha256:f0c45f68a91569c6499ae686ed6d7c532a541035845a3b14ff519eb055c9e0f7`.
The public `elix.cool/src/v3_client_integrity.mjs` SHA-256 matches the corrected
local file: `d8f2635cc7a532d43e665fb763df090dc70a8aa21b60652c51102e829cffdec0`.
The regression test SHA-256 is
`9c37a5bf92cd15167c03422b7ef164e0db100d4cefe12a118f8ee089aa5084ba`.
A fresh user-controlled registration/login remains necessary after refreshing
any already-open page; no successful human authentication is claimed.

## Follow-up: TestFlight App Attest configuration

The TestFlight registration request at 2026-12-10 17:33:37 Asia/Taipei returned
503 from `/api/v3/auth/passkey/register/verify`. The user supplied
`client_integrity_failed/integrity_verifier_unavailable: Apple App Attest app_id
is not configured on the server`; the aggregate iOS integrity metric confirmed
that reason. Both native Apple configuration variables were absent.

Configured Core with `APPLE_APP_ATTEST_APP_ID=K3X2X4CL3H.com.reviz.elix` and
`APPLE_APP_ATTEST_ROOT_CA_DER_B64`. The App ID is consistent with the TestFlight
release verifier and the 1.0.17 (2026121001) archive metadata (team K3X2X4CL3H,
bundle com.reviz.elix). Downloaded the public App Attestation Root CA from
Apple's official PKI repository over verified HTTPS, verified its self-signature
and validity, and matched the independently retrieved DER SHA-256:
`1cb9823ba28ba6ad2d33a006941de2ae4f513ef1d4e831b9f7e0fa7b6242c932`.

Core revision `ansible-relay-prod-00072-tuw` receives 100% traffic. The image,
service account, secret references and all unrelated environment settings match
the previous revision. Candidate and public health/readiness checks passed.
Fresh iOS integrity challenges followed by deliberately incomplete attestations
now return 403 `app_attest_missing_key_id`, rather than the configuration 503,
and issue no session cookie. No account was created by these checks. Real-device
App Attest and Passkey success still require the user to retry in TestFlight.
No client rebuild, database migration, integrity bypass or development-mode
attestation acceptance was introduced.

Constitution Review: this configuration completes the existing mandatory native
hardware-attestation path, preserving production trust and fail-closed checks.
It does not change identity tier, custody or ranking semantics, and does not
establish full repository compliance.

Apple sources:
- https://www.apple.com/certificateauthority/private/
- https://www.apple.com/certificateauthority/Apple_App_Attestation_Root_CA.pem
- https://developer.apple.com/documentation/devicecheck/validating-apps-that-connect-to-your-server

## Follow-up: Arc reported an expired session during Passkey sign-in

Arc's console showed HTTP 401 from `/api/v3/auth/passkey/login/verify`, before
session creation. Production Core request logs show two such failures at
18:07:44 and 18:07:59 Asia/Taipei on `ansible-relay-prod-00077-foj`.
The old response body was unavailable because DevTools was opened afterward;
the exact Arc rejection reason is not yet established. It must not be assumed
to be the same `unknown_credential` previously reported by the iPhone.

The frontend classified every 401 except `session_expired` as unauthenticated,
then displayed expired-session copy. Passkey lookup/signature failures and
invalid, expired or consumed challenges now receive distinct semantic types
and localized instructions. Actual session failures retain session-expiry copy.
No credential is deleted, rebound, automatically registered or accepted by this
change. A failed registration leaving an orphaned local Passkey is described as
a possibility, not a confirmed diagnosis.

Constitution Review: this is reason-coded error presentation for the existing
hosted authentication path. It preserves all Passkey and integrity checks and
does not change custody, account binding or trust tiers. The current compliance
review's broader known gaps remain applicable.

Validation: an end-to-end client error regression exercises actual HTTP response
decoding, normalization and Chinese/English presentation for seven server
rejection codes. It checks that no automatic registration or retry occurs.
That test and the existing taxonomy, UI text, i18n and hosted auth client tests
passed locally. Full local tests cannot bind loopback in the sandbox, so the
complete suite runs during Cloud Build against the current production image.

The production baseline is frontend `ansible-web-prod-00061-naj`, image
`sha256:6924ab4cc9c13280f9d066f440be56f51070a880637e64ac81d6c892d6407c96`,
from source `b5c80c8d525690c7d8fa38b6bf63e0a17bbc934f`. Before changes, all
three modified modules matched the public production bytes by SHA-256.
Build `f49b5e54-b3cc-49a5-ba99-acd89a97bc09` layers only these modules onto
that immutable image and runs all frontend tests in a separate validation
stage, preserving the newer production account/settings changes.

Build succeeded with all frontend test files passing. Candidate revision
`ansible-web-prod-00064-qun` served the expected three modules and HTTP 200;
its container settings, environment and service identity matched the baseline
apart from the image. A desktop/Cloud Shell disconnection interrupted the first
traffic-switch attempt, leaving revision 00061 at 100%. After reconnecting,
confirmed that state before completing the switch. Revision 00064 now receives
100%, its three public `elix.cool` modules exactly match the tested bytes, and
the temporary candidate tag has been removed. Final image:
`sha256:62fa9b901fc223fa92a96e68e5bc29d2624a54d43468ccc1b5b48d50d307336b`.
Arc was hard-reloaded and returned to sign-in mode. Actual Passkey sign-in and
the precise rejection reason still require the user's system authentication.
