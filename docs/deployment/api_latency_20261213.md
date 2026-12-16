# API latency and notification scheduling — 2026-12-13

## Production outcome

Core `ansible-relay-prod-00109-rez` and Web `ansible-web-prod-00120-maq` receive 100% of traffic. No database migration. Existing authorization, signature, public visibility and moderation checks remain in force.

Core image: `asia-east1-docker.pkg.dev/elix-498805/ansible/ansible-relay@sha256:38b8951e1658de8104e88dc08b57f7ffdf45040ebabbbdbf1ef7ec780662bc14`.
Web image: `asia-east1-docker.pkg.dev/elix-498805/ansible/ansible-web@sha256:da36acdc8eb016d722b65557437f5431d3ad5a16bb3d91d330f35a3d15e4a688`.
Cloud Build: Core `b8e4ca7b-eddd-45d0-a0a6-dde30c9b15ab`, final Web `d64666ba-8854-4635-80df-bfa0098878f6`.

## Client behavior

Ordinary routes and initial rendering do not fetch notifications. An independent client timer starts after startup; its first automatic request runs after five minutes. Configure the public runtime setting through Web environment variable `NOTIFICATION_POLL_INTERVAL_MS` (default 300000; accepted 10000–86400000). Explicit notification-page visits, manual refresh and mark-read refresh remain immediate. Ticks skip active route loads and paginated notification views; slow polling does not overlap. In-flight V3 requests are shared per account/cursor and time out after five seconds. Pending results from an old account are discarded. Other pages update only badges, preserving editor DOM and focus. Display snapshots are in memory and cleared on account changes.

The proxy cancels upstream work on client disconnect and reports upstream duration using Server-Timing. Session restoration still runs on each route; superseded restoration cannot launch stale route APIs.

## Validation

Full Web suite passed, plus additional configurable interval and badge-only DOM checks. Backend notification/content visibility/legacy signature/safety/read-plane regression suite: 38 tests passed. Synthetic full-page local workload: 705 to 8 queries, warm approximately 41 ms to 2–3 ms.

Production read-only transaction benchmark, same account and 35 returned items, three samples per image:

| | Before | After |
| --- | --- | --- |
| Elapsed | 8.941 / 9.144 / 8.820 s | 2.034 / 1.764 / 1.713 s |
| SQL queries | 7296 / 7286 / 7286 | 1371 / 1361 / 1361 |

These measure notification projection directly against the production database, not end-to-end browser navigation. The transaction enforces READ ONLY; temporary ETS tables allow existing lazy identity read-through without starting application background services. Evidence records counts/timings only. The Web proxy/auth latency gap remains a separate unresolved measurement; this rollout does not claim to fix it.

Candidate and production checks: Web assets/config 200, Core health 200, unauthenticated notifications 401 through Core and Web, live runtime setting 300000. Traffic readback and benchmark logs are under `scripts/release/api-latency-20261213/`.

## Rollback

Restore Core traffic to `ansible-relay-prod-00107-xey` and Web traffic to `ansible-web-prod-00118-zif` using Cloud Run update-traffic. No migration rollback is needed.
