# Web/native feed parity — 2026-12-11

Status: deployed to production; `ansible-web-prod-00084-jol` serves 100% of traffic.

## Behavior

- Signed-in home uses the current session DID with `/api/v1/home`.
- Anonymous home and empty-query discovery use `/api/v1/explore`.
- Same native defaults: 50 items, chronological order, no trust filter. The
  verification-first and trust-tier-2 options are explicit and retained when paging.
- Mixed notes, ideas, discussion threads and replies preserve server IDs and
  order. No client regrouping or latest-reply bumping changes the stream.
- Host metadata, board metadata and feed load concurrently. Home no longer
  queries every board or separately resolves every author profile.
- Notification badge requests run in the background. A late response cannot
  replace a newer route/account; editing a field is not interrupted by a badge
  refresh. The dedicated notification page still waits for its own data.
- Discovery uses a centered full-width content column. Empty-query discovery
  shows the public feed directly; people and board results appear for searches.

## Validation

- 47 Web test files passed, including endpoint/parameter parity, mixed-content
  order, cursor preservation, HTML escaping, parallel request start, background
  notifications, stale-response isolation, and startup loading/failure handling.
- Live public read-contract comparison for the user's DID: 3 home items and
  50 explore items; IDs, order and cursors match native-compatible calls.
- Home request count: one feed plus two metadata requests. No board-feed or
  author-profile fanout. Notification latency is outside the page load path.
- Sample production API request latencies ranged from 0.027 to 3.713 seconds;
  these are individual server requests, not a promised end-to-end page time.
- No Relay, database migration, identity mapping or App binary change.
- Initial candidate browser checks: home 50 mixed items; older page 16 items;
  sort/filter controls reset pagination and retain one another; tier-2 empty
  result is explained; discovery 50 items; no console errors.
- Final candidate browser check confirmed discovery renders 50 items in a
  centered 760 px column at desktop width.
- Production `https://elix.cool` browser check: loading shell appears first,
  then 50 mixed murmur/note/post/thread items with chronological selected;
  no console errors. Visual layout checked on the actual rendered page.
- Browser checks used an anonymous session. Authenticated home parity was
  checked through the live read contract for the user's DID and automated
  session/route tests; no user sign-in credentials were used in the browser.

## Release

- Production revision: `ansible-web-prod-00084-jol` (100%).
- Rollback revision: `ansible-web-prod-00080-tas`.
- Candidate tag removed after verification; final traffic remains 100% on
  `ansible-web-prod-00084-jol`. Temporary deployment credential copy removed.
- Relay remains `ansible-relay-prod-00092-hib`; no database changes.
- Compare clients using the same account, home/explore tab, sorting and trust
  filter. Existing open Web tabs must reload to receive the new modules.

Plan: `docs/superpowers/plans/2026-12-11-web-native-feed-parity.md`.

Final build: `5520d7c7-c836-4b5e-aae8-6af18ff378aa` (SUCCESS, Web tests and image build).
Source: `gs://elix-498805_cloudbuild/source/1797001612.274036-29b0dcfbfd2c463baec0b787394b2e08.tgz`.
Image digest: `sha256:4c040480685b7eef5a104a62b8c327d942bf96ee3d9e8613b61701daa99206d6`.

Initial candidate build `a84cab28-941e-46cf-8135-8508723b11e2` was verified
without production traffic and superseded to correct discovery layout.
