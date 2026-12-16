# Notification continuity — 2026-12-11

Status: production Relay and Web deployed; TestFlight 1.0.17 (2026121104) uploaded.
The earlier production content/follow migration remains unchanged. Rollout proof:
[notification_web_rollout_20261211.md](notification_web_rollout_20261211.md).

## Behavior

- `GET /api/v3/notifications` requires the current hosted session. The caller
  cannot choose another recipient DID. The response is `no-store` and includes
  only the authenticated account's mapping sources and current notifications.
- Replies, old-DID mentions, reactions and current incoming followers use stable
  event IDs and original dates. Deleted, non-public, moderated or invalid legacy
  parents are filtered. Cursor pagination handles equal timestamps and pages
  whose candidates are all filtered. Data mapping never grants signing or
  authentication authority.
- App and Web reuse old read markers. Reply/mention classification changes and
  mapped follower DIDs retain read aliases. Web retains original old-DID storage;
  Native reads only public notification read IDs from an existing SQLite file
  opened read-only, after checking the locally saved identity against the
  server-confirmed source DIDs. No database schema upgrade or business sync runs.
- Native read state is scoped by Core origin/account. Notification categories
  retain existing local settings. Read state and local/private message records
  are never uploaded. There is no server notification/read-state table.
- Native V3 exposes a notification bell, unread count, mark-read controls,
  category settings, pagination and links to the relevant content/profile.
- `POST /api/v3/push/tokens` and `/unregister` use the V3 session, not legacy
  signing keys. Re-registration removes mapped old-account registrations for
  the same installation only, preserving other devices and accounts. Public
  wake recipients use data mapping; private messenger/identity-alert routing
  keeps its original boundary. Logout queues unregister before session revoke.
- Push remains opt-in and content-free. Reads, backfill and the previous account
  migration do not trigger historical pushes. Pending wakes check the latest
  category opt-in before dispatch. APNS is supported by the existing provider;
  Android FCM still has no native provider and reports push unavailable. In-app
  notification reads work independently of platform push availability.

## Rollout

1. Deploy the compatible Relay modules and the three V3 routes before Web/App.
   Use a scoped release; the workspace contains other uncommitted work.
2. No new database schema or account migration execution is needed. This uses
   existing `legacy_account_mappings`, current hosted content and follow edges.
   Do not rerun or alter the immutable account mapping receipts.
3. Deploy Web, then build/release Native. Existing-device read markers migrate
   when the V3 notification page loads. Opted-in devices renew push bindings
   using their authenticated V3 session and current transport token.
4. Verify signed-in notification pagination, old read status, self-action
   suppression, profile/content links and push opt-out on physical devices.
   APNS/FCM transport delivery has not been exercised against production devices
   by this change; automated tests use an isolated sender/token provider.

## Checks

- Relay full suite: **598 passed**.
- Web full suite: **46 test files passed**.
- Native related suite: **43 passed**; static analysis: no issues.
- Independent user execution: **29 passed** across the four requested Native
  notification/lifecycle files.

Native check (the CI flag prevents Flutter's unnecessary Azure metadata probe):

```bash
cd ansible_node/app
CI=true FLUTTER_SUPPRESS_ANALYTICS=true flutter test --no-pub \
  test/v3_notification_read_store_test.dart test/v3_notifications_test.dart \
  test/v3_thin_client_test.dart test/v3_native_lifecycle_test.dart \
  test/v3_editorial_redesign_test.dart test/reaction_bar_test.dart
```
