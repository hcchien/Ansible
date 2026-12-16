# Web Google / GitHub Lv.1 verification

The user clarified that Google/GitHub are for verification of an already signed-in
account, not alternative login methods. Add explicit account-page actions and a
callback that refreshes server-issued qualifications. Keep Passkey login intact.

## Constitution Review

Read the engineering constitution and current compliance review. Use the existing
isolated Issuer OAuth exchange and keyed nullifier binding. Provider subjects,
profile data and tokens never enter the public profile or browser storage. The
browser stores only a short-lived state/provider/account binding in sessionStorage;
authorization codes stay in memory and are immediately removed from the address.
Maintain the `bind_oauth` reCAPTCHA gate, explicit consent, single-use state,
account binding, no automatic transfer, and distinct Lv.1/Lv.2 labels. This change
does not establish full repository compliance.

## Implementation and verification

- Account page: Google/GitHub verification actions, pending state, meaningful
  cancellation/configuration/conflict errors, and server-refreshed tier.
- Callback: exact approved redirect `/oauth/callback`, provider URL allowlist,
  per-tab state and account checks, bounded expiry, no replay or automatic retry.
- Issuer: PostgreSQL-backed single-use OAuth state for Cloud Run instance changes;
  fixed redirect allowlist and S256 PKCE for both providers. No provider tokens or
  subject identifiers in the state table. Expired state is invalid and pruned.
- Test client callback security and UI integration; test issuer state reuse,
  account/provider/redirect mismatches and both PKCE requests. Run the affected
  complete suites before deploying.
- Configure production OAuth clients only for Elix, with minimal identity scopes;
  store secrets through Secret Manager. Preserve current production source and
  unrelated environment settings. Real user consent completes final validation.

## Cross-provider email deduplication (user confirmed 2026-12-10)

Keep provider subject uniqueness and additionally reserve HMACs of verified
emails in the same isolated verified_nullifiers store, with a separate shared
oauth_email domain. Google supplies its verified email; GitHub requires the
read-only user:email scope and all verified addresses from its email endpoint.
Unverified/public-profile addresses are insufficient. Gmail/googlemail addresses
canonicalize dots and plus tags; other domains retain local-part spelling and
alias syntax. Unknown aliases cannot be inferred, and Lv.1 is not one-person
verification. Existing historical bindings acquire email coverage only after
explicit re-verification; do not claim retroactive coverage.

Reserve subject and email hashes atomically, including rotation keys: overlapping
concurrent verifications must not both succeed for different accounts. A failure
must leave no partial reservations. Same-account, different-provider verification
is allowed. No OAuth transfer or automatic reservation release on logout,
qualification expiry, revocation, or a changed provider email. Recovery/deletion
must explicitly reconcile the complete reservation set; do not silently bypass
old reservations. This narrows the existing generic transfer behavior for OAuth.
Disclose email deduplication before consent. No raw emails in persistent storage,
logs, Relay responses, public profile, or client storage. Email HMAC rows are
internal duplicate reservations, never independently issued qualifications.

## Deployment checkpoint — 2026-12-11 (Taipei)

- Local frontend full suite, Issuer `go test ./...`, and nullifier race tests pass.
  Cloud Build `f0dc192c-11d5-4c56-85eb-a0051b61479d` succeeded, including real
  PostgreSQL 16 concurrency/rollback/state tests and the complete frontend suite.
- Production Issuer revision `issuer-prod-oauth-20261211a` and frontend revision
  `ansible-web-prod-oauth-20261211a` are Ready and each receives 100% traffic.
  Issuer image: `sha256:392b25fc0ef56e50f0f312c6b1ccc0c7fd9b51d5b95552ec3bd2f29747375346`.
  Frontend image: `sha256:4b778bba9dcd76439fc723e300715653b01b441eb844c515aa15a2359e8aa908`.
- Build overlays were compared with their immutable production baselines before
  deployment. Existing Core deployment and reCAPTCHA/App Attest settings preserved.
  Unrelated working-tree changes were not included.
- Google `Elix Lv.1 Verification Web` and GitHub `Elix Lv.1 Verification`
  (application 4102146) use exact callback `https://elix.cool/oauth/callback`.
  Google audience is production/external following explicit user approval;
  existing shared-project clients/domains preserved.
- Google client ID: `943588706060-n7abt4p8h3a95rkb5b6uut6j17sua3hj.apps.googleusercontent.com`.
  GitHub client ID: `Ov23ctaxydCeyG3j3b0a`.
- Secret Manager version 1 of `elix-oauth-google-client-secret-prod` and
  `elix-oauth-github-client-secret-prod` is mounted only on issuer-prod. Accessor
  grants are secret-specific to `issuer-passport-prod@elix-498805.iam.gserviceaccount.com`.
  No secret values in source, build context, logs, or this plan.
- Production Google/GitHub start calls returned 201; verified minimal scopes,
  PKCE S256, exact redirect, and consumed-state replay rejection. These smoke
  states did not create accounts or qualifications. Actual authenticated web
  account action reached Google's account chooser successfully.
- The agent did not select a provider identity or submit user consent. On the
  final production page reload, hcchien visibly showed Lv.1 verified account;
  the consent interaction itself was not observed by the agent.
- Provider button follow-up uses official Google HTML-configurator SVG and GitHub
  Invertocat SVG, localized Continue wording, and explicit Lv.1 context. Google
  Sans Latin subset is self-hosted with OFL; no additional third-party requests.
  The source archive currently supplies gradient assets while the official HTML
  configurator supplies the four-color G; use that official configurator SVG
  unchanged rather than drawing a replacement.
- Follow-up frontend build `4c23b843-10f9-4037-b648-36f43bad53c8` succeeded,
  including the complete frontend suite. Revision
  `ansible-web-prod-oauth-icons-20261211a` receives 100% traffic. Its image is
  `sha256:7430b5f582e606ba92ee1fccff8bc9eab3947333dce907492be4a495f29292f6`.
  Base is the deployed frontend digest above; overlay includes only renderer,
  localization, styles, asset/font MIME type, provider assets, and validation files.
- Final browser smoke confirmed both localized provider buttons and both loaded
  official images; visual inspection passed. Public callback headers remain
  no-referrer/no-store with a root base URL.

## Verified account UI follow-up — 2026-12-11

### Constitution Review

Use only the authenticated account's server-returned effective trust tier to
present qualification status. Lv.1 or Lv.2 replaces OAuth actions and pre-consent
copy with a completion message. Lv.0 retains both provider actions. Refreshing
expired/revoked qualifications restores the entry when no qualifying grant
remains. No qualification, custody, integrity gate, data disclosure, duplicate
reservation, public access or authorization rule changes. Lv.2 remains distinct
and its existing verification entry is preserved; no external hosts involved.

Existing account UI tests cover completion hiding, Lv.2 hiding and restoration
after the server reports Lv.0. Deployment is a renderer/localization overlay on
the preceding immutable production frontend image.

Cloud Build `6b017623-aaea-4204-9466-522ba4ed0f6d` passed the full frontend suite.
Image: `sha256:4c47081e5f4a5a8e7c0598bd6c2590d1da270ec555021a55b91ea8ec0c890052`.
Revision `ansible-web-prod-oauth-verified-20261211a` now receives 100% traffic.
Production reload of hcchien (Lv.1) showed the completion message, no Google or
GitHub verification buttons, and the retained Lv.2 mobile verification guide.
