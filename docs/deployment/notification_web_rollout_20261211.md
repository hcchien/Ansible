# Production notification and Web rollout — 2026-12-11

Status: deployed to production; both new revisions serve 100% traffic.
Verified at 2026-12-11T22:40:07+08:00.

## Scope

Deploy the latest tested Web component and its notification API dependency.
No database migration, mapping replay, historic push, or feed behavior change.
The Relay image overlays only AccountNotifications, V3NotificationsController,
Push.WakeScheduler and Web.Router on the exact production base image.

## Release identity

- Project: `elix-498805`; region: `asia-east1`.
- Cloud Build: `b4e0ba5e-962f-4661-a512-040d7f95f24b` (SUCCESS).
- Source: `gs://elix-498805_cloudbuild/source/1796999419.310699-6112891f7b064d1ebdd03ecb9f4900d1.tgz`.
- Manifest SHA256: `3906c0e587f9aed0099c8065b796838e91495e4613f49f10c9961112775c82aa`.
- Relay revision: `ansible-relay-prod-00092-hib`.
- Relay digest: `sha256:6cd0426c730d30610dafb1de78a7a68e40193cee3278d86d2465e007d54a9bbc`.
- Web revision: `ansible-web-prod-00077-gap`.
- Web digest: `sha256:405d25b520f60499ed6464746183e819c70c20ba887fdbd079c5c3db5db84a55`.
- Recipes and manifest: `scripts/release/notifications-web-20261211/`.

## Checks

- Web full suite: 46 test files, local and Cloud Build passed.
- Relay notification and push regressions: 28 tests passed against the existing
  `elix_account_mapping_test` database.
- Candidate health/readiness: HTTP 200. All three new V3 notification/push
  endpoints reject unauthenticated requests with HTTP 401.
- Candidate public explore response: all 66 items identical to production baseline.
- Candidate Web: root HTTP 200; all five changed notification modules exactly
  match the staged release bytes.
- Production `https://elix.cool`: root and five notification modules HTTP 200;
  module bytes match the release. Same-origin notification proxy returns the
  expected HTTP 401 without a session. Public explore remains identical (66 items).
- One initial Relay startup signal was logged before readiness; subsequent health,
  readiness, read-only verification and production HTTP checks passed.
- Final service state: both revisions Ready, 100% traffic; temporary tags removed.
- Packaging reproduces the archived manifest exactly.
- Read-only production job `ansible-relay-prod-migrate-xhkfx`: 2 mapping sources,
  35 notifications (33 thread replies, 2 followers), no duplicate IDs or self
  notifications, no additional page. No database writes occurred.
- Job default arguments remain `eval`, `AnsibleRelay.Release.migrate()`; the
  notification verification uses a per-execution override, not a migration.

## Rollback

Restore Web traffic first, then Relay if required:

```bash
gcloud run services update-traffic ansible-web-prod --project=elix-498805 --region=asia-east1 --to-revisions=ansible-web-prod-compact-ui-20261211a=100
gcloud run services update-traffic ansible-relay-prod --project=elix-498805 --region=asia-east1 --to-revisions=ansible-relay-prod-00089-hip=100
```

If rolling back the Relay image, also restore the migration job image to
`asia-east1-docker.pkg.dev/elix-498805/ansible/ansible-relay@sha256:c17f1a1e298161a9062f933320159226c51163d684b022fe9024ccf56eb70adb`.
No data rollback is required by this release.

## Remaining separate work

Web home still aggregates public board threads by last activity. Native signed-in
home uses the followed-account feed; explore uses the public explore endpoint.
This deployment does not align those feed semantics. Real-device notification read
continuity and APNS delivery still require signed-in device verification.

## Subsequent Web startup correction

The later Web revision `ansible-web-prod-00080-tas` adds initial loading UI and
bounds notification failures. See [web_startup_fix_20261211.md](web_startup_fix_20261211.md).
Relay remains `ansible-relay-prod-00092-hib`.
