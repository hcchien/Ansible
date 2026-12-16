# Inline replies release — 2026-12-13

## Scope and Constitution Review

Release of the already reviewed inline-reply implementation. Existing session ownership, terms acceptance and server publication policies remain in place. No backend or database migration; no new identity or storage behavior. See `docs/superpowers/plans/2026-12-13-inline-replies.md`.

## Validation

Full Web suite passed during implementation. App release checks: Flutter analysis passed and 91 tests passed.

## App

The user completed the normal Terminal build. The agent independently reran `--verify-only`: **1.0.17 (2026121301)**, bundle ID `com.reviz.elix`, matching archive, production signature and APNs entitlement all passed. No upload was performed. IPA: `deliverables/ios/1.0.17-2026121301/Elix.ipa`; verification log and checksum: `scripts/release/inline-replies-20261213/`.

## Web rollout

GCP reauthentication completed. Cloud Build `41961727-a58f-4dbd-9086-299ec4f974f5` succeeded. The overlay contains only `forum_ui_app.mjs` and `forum_page_renderers.mjs`, on the verified previous production image. Production revision `ansible-web-prod-00112-ros` now serves 100% of traffic. All 16 preview checks and 16 public-domain checks passed, including asset hashes/cache headers, public content/engagement reads and private API authorization. No HTTP 5xx was observed for this revision during verification. Rollback target is `ansible-web-prod-00110-fes`.

Recipe, hashes and release evidence are in `scripts/release/inline-replies-20261213/`.
