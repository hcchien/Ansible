# Notification API and navigation latency

## Evidence

Production traces show notification reads taking 14–18 seconds and overlapping
across rapid page changes. Some auth/me requests take 2–10 seconds at the Web
proxy while matching Core traces take 15–34ms. That latter gap is not yet proven
to be a query problem. Do not claim the CSS change caused it.

## Constitution Review

Read constitution V2.0 and the current compliance review. This change preserves
hosted custody and current session verification on every route and API call.
No private content, raw identity data or auth tokens are cached. Notification
projection must retain current public-content, ancestor, moderation and legacy
signature checks. Read state remains device-local. No schema or ranking change.
A request-local memo eliminates duplicate reads only during one notification
projection; it is discarded even on failure. No visibility cache crosses a
request. Account changes must invalidate pending notification work.

## Changes and validation

- Replace correlated ownership scans with a shared owned-content relation.
- Reuse parent/board/content reads within one notification request.
- Collapse overlapping Web notification loads per account/cursor without
  retaining successful response bodies across requests. Keep current session
  restoration and every write authorization check intact.
- Propagate notification timeout cancellation and stop abandoned upstream proxy
  requests when the client disconnects, without changing timeout/body limits.
- Test query count on a full page, visibility changes between reads, equivalent
  recipient selection, account switches and overlapping route transitions.
- Run full Web tests plus notification, content/legacy visibility and safety
  backend tests. Compare the same synthetic full-page workload before/after.
- Deploy only tested patch modules/assets on the current production images,
  verify candidates before traffic switch, then recheck public reads and
  unauthenticated private API rejection. No data migration is required.

## Notification scheduling

Ordinary route loads and initial rendering must not fetch notifications. A client interval starts after startup, defaults to 300000 ms, and is configurable through NOTIFICATION_POLL_INTERVAL_MS (validated between 10000 and 86400000 ms). The first automatic refresh occurs after one interval. Skip ticks during route loads and avoid overlapping polling requests. Explicit notification-page visits and manual refresh fetch immediately. Background results update only badges on other pages; account changes clear the in-memory display snapshot.

## Native App follow-up

Constitution Review: notification scheduling changes preserve current authenticated API requests and per-account read storage, and introduce no identity, visibility or ranking changes. Native notifications use a configurable five-minute timer, no login/startup notification request, pause while backgrounded, and restart the interval on resume. Push wake and explicit notification-screen refresh remain immediate. Guard overlapping refreshes, cancel the timer on disposal, and retain session epoch guards. Build and upload 1.0.17 (2026121304) after regression checks.
