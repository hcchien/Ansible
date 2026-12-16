# Web startup blank-page fix — 2026-12-11

Status: deployed; revision `ansible-web-prod-00080-tas` serves 100% traffic.

The first browser load reproduced an empty root until route requests completed.
The application did not paint a shell before awaiting the route, and authenticated
routes also waited for notification reads. The user's exact signed-in browser
failure was not directly reproduced; no existing user session was accessed.

Changes:
- Initial HTML contains visible loading and reload controls before modules load.
- App startup renders a loading shell before awaiting the first route.
- Route failures render an explicit error and retry button, including startup.
- Notification failures or requests exceeding five seconds no longer fail the
  entire route; the notification page indicates unavailability instead of
  claiming no notifications exist.
- Startup promise rejection is handled after the app renders its error.

Verification:
- All 46 Web test files passed locally and in Cloud Build; they include pending/rejected first load
  plus failed/stalled notification regression cases.
- Only eight Web files differ from the preceding release (including two tests).
- No Relay code, identity mapping, database state or feed semantics changed.

Build: `31570221-be70-4188-8aee-389c5757a42e`.
Source: `gs://elix-498805_cloudbuild/source/1797000467.090263-22cb01b8b4794d5cb239f1694abb2911.tgz`.

Candidate revision: `ansible-web-prod-00080-tas`.
Image digest: `sha256:81eec71ec80aef37f863494976bf2e2d2650211282f2c3bb6c6b90dbf520d459`.
Browser verification observed the loading shell followed by the complete public
feed, three boards and navigation; screenshot confirmed visible rendering.
No browser error logs were observed during that check.

Production browser check at `https://elix.cool`: visible loading shell followed
by the public feed and board navigation; no browser error logs. This check used
an anonymous browser; the signed-in error paths are covered by regression tests.
