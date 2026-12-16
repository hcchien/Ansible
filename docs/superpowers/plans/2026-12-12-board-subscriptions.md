# Account board subscriptions

## Constitution Review

Reviewed the engineering constitution and compliance review. Explicit subscribe/unsubscribe actions store a minimal private account preference on the hosted V3 server. Public reading remains available without authentication or verification. Posting eligibility is unchanged. Preferences are visible only to the session owner; public reader DID hints cannot disclose them. No new Ops/projector or silent upload of legacy local subscriptions. Existing compliance gaps remain outside this change.

## Implementation

- Add an indexed unique account/board relation with cascading deletion, session-scoped read and idempotent set APIs. Cookie mutations require an allowed Origin; bearer sessions support native clients.
- Add an authenticated home endpoint combining followed authors and subscribed public boards in a single paginated content query. Preserve moderation, public visibility, progressive engagement and explore fallback for empty preferences.
- Web and App show subscribed and other boards, with explicit subscribe/unsubscribe controls in directories and board pages. Account-scoped loading/error handling and request generations prevent stale state after switching accounts or completing writes.
- Verify privacy, idempotence, feed inclusion/deduplication, UI controls and client state transitions. Deploy backend migration before clients in a later release.

Legacy V2 subscriptions are device-local and are not automatically imported.

## Completed implementation and validation

- `GET /api/v3/board-subscriptions` returns only the authenticated owner's canonical hosted board IDs. `POST` accepts `board_id` and a boolean `subscribed`, canonicalizes aliases, and returns a confirmed state. Cookie writes validate `WEB_ALLOWED_ORIGINS`; bearer tokens support native clients. Private responses use `Cache-Control: private, no-store`.
- `GET /api/v3/home` resolves the account from its session. Its SQL predicate unions followed authors and subscribed board roots without duplicating content. Board aliases resolve in one batch, rather than one query per subscription. Existing public `/api/v1/home?reader=...` retains its public follow behavior and never uses private subscriptions.
- Web directory sections and App filter chips distinguish subscriptions from other boards. Both directory and board detail toggle state. Metadata loads separately from content, failures remain explicit/retryable, writes await confirmation, and stale requests cannot overwrite a different account or a completed native write.
- Backend full suite: 618 passed. Web: all 50 test files passed, including five new subscription/interaction tests. Native: 63 tests passed across subscriptions, lifecycle, editorial UI, progressive feed, thin client, safety, reactions, notifications and passkeys. New widget test verifies directory/detail toggles at 375px width.

## Release order and limitations

1. Back up production, deploy the backend containing migration `20261212000001_create_hosted_board_subscriptions.exs`, and run the migration before serving the new endpoints.
2. Verify anonymous rejection, authenticated owner-scoped list, cookie Origin handling and authenticated home in production. Retain `https://elix.cool` in `WEB_ALLOWED_ORIGINS`.
3. Deploy Web and build/upload a new App build (current previous upload is `1.0.17 (2026121204)`; use a new build number).
4. Verify subscribing on one client appears on the other after refresh, and that home includes the chosen board's posts.

Production migration, backend/Web rollout and App build 1.0.17 (2026121205) are complete; see `docs/deployment/board_subscriptions_20261212.md` for evidence and rollback. TestFlight upload succeeded at 21:12:19 Asia/Taipei; Apple processing/internal group availability still needs verification. Existing V2 subscriptions remain device-local and have not been silently imported. Rollback clients/backend without dropping the new table preserves any preferences already selected.

## Compact control follow-up

Reduce subscription controls in both clients to a small icon and label, with a check and subtle tint for the subscribed state. Preserve touch targets, accessible action labels, account boundaries and existing subscription behavior. This is a presentation-only adjustment with no additional constitution or storage impact, and requires a subsequent Web/App release.
