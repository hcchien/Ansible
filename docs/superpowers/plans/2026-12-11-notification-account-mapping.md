# Notification continuity after V2 account mapping

## Constitution Review

This extends the user's explicit account-data migration. Mapping receipts are
used for notification attribution only, never login, signing or private-data
access. V3 sessions remain authoritative. No private messages, local content,
read state or signing keys are uploaded. Public current-content notifications
are derived on demand; no persistent server notification/read table is added.
Existing public-content/moderation checks remain. Push is opt-in, content-free,
and device registrations are renewed by authenticated V3 clients. Old device
bindings may be removed only for mapped source accounts and the same device.
No qualifications, custody, ranking, verification or nullifier behavior changes.
The existing compliance review's unrelated gaps remain open.

## Implementation

- Authenticated, cursor-paginated notification query over current public
  replies/mentions/reactions and current incoming follow edges. Return mapping
  source DIDs separately from identity/authentication aliases.
- Stable event IDs and original timestamps; server query/rebuild never pushes.
- Web merges old-DID local read IDs into the authenticated destination, retains
  originals, and supports current content plus personal idea/note routes.
- Native V3 notification screen and device-local read markers. Import only read
  event IDs from an existing legacy SQLite store when the locally saved identity
  is one of the server-confirmed source DIDs. Open the legacy file read-only;
  no schema migrations, business sync, private payload reads or writes.
- V3 session-authenticated push registration and same-device old-binding cleanup;
  opt-in preferences and logout cleanup. Resolve public notification recipients
  through data mapping; keep private messenger routing unchanged.
- Tests cover account isolation, mapped mentions/self-events, hidden/deleted
  targets, stable read IDs, pagination, token replacement, and no history pushes.

## Validation checkpoint

- Relay: 598 tests passed, including 6 notification mapping cases. Targeted
  notification/push suite: 17 passed.
- Web: all 46 test files passed, including notification read-state merging,
  session-account matching, pagination and no read-state uploads.
- Native: 43 related tests passed, covering notification read import, account
  isolation, original SQLite bytes unchanged, push renewal/logout, V3 lifecycle,
  editorial UI and reaction timer regression. Dart analysis: no issues.
- The user independently ran the four notification/lifecycle test files:
  29 passed. Dependency update suggestions were informational.
- Flutter's Azure environment auto-detection initially caused automatic approval
  rejection of a metadata request. Inspected the installed tool's BotDetector;
  its supported `CI=true` flag short-circuits the detection before any metadata
  request. Tests then ran successfully with analytics disabled. No metadata
  response or environment credential was read, and no security setting changed.
- This change has not been deployed or included in a published App build.
  Rollout details are in the notification continuity runbook.
