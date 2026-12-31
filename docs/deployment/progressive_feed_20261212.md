# Progressive feed loading — 2026-12-12

> 此文件為歷史紀錄。文中舊的 TestFlight 腳本 `elix_testflight_20261212_progressive.sh` 已移除（可從 commit `59cefe03` 查閱）。目前請使用 `scripts/release/elix_testflight.sh`，預設只建置。參見 [iOS TestFlight 發布](ios-testflight.md)。

Status: Relay and Web deployed to production on 2026-12-12, both serving 100%
traffic. Database index migration completed and validated. Build 1.0.17
(2026121202) was subsequently verified in App Store Connect after the Terminal
upload. The App Store version was submitted on 2026-12-12 at 13:26 Asia/Taipei
included all 12 existing localizations. Apple rejected that submission on
2026-12-12 under guideline 1.2 (UGC precautions). Follow-up remediation and
remaining physical-device recording/build gates are documented in
`ugc_safety_20261212.md`.

## Result

Web home, discovery, board and profile pages return their content before ancillary
metadata. Native V3 feeds paint before the board directory finishes. Home,
discovery and board cards obtain engagement in separate batches, up to 100 exact
entity-type/id pairs per request. Personal native timelines use the same path.
Unknown counts display a dash and reaction selection waits for the current viewer
selection; an engagement failure retains readable content. Web exposes retry;
native pull-to-refresh retries. Replies are fetched one page at a time on detail
screens instead of loading the complete discussion/reaction history. Board card
requests select roots before pagination, so reply bodies do not fill that page.

Web detail roots use the current V3 content endpoint and its `content` response,
not the legacy V2 read endpoint. Thread locks are carried into the initial card
before supplemental metadata finishes. Reply bodies paint independently of reply
statistics. Route/request/account guards discard late results; reaction writes
invalidate pending statistics so older selections cannot overwrite accepted ones.
Background renders preserve active text fields and open reaction menus.

## API and backend

- Existing feed clients keep inline counts by default. New clients send
  `include_engagement=false`; items carry `engagement_loaded=false`.
- `content_only=true` excludes reaction records from paged discussion content.
  Board lists additionally send `roots_only=true` to return thread/idea/note roots.
- `POST /api/v1/engagement` accepts `targets` containing 1–100 objects with
  `entity_type` and `entity_id`, plus an optional public `viewer` presentation hint.
  It returns only target references, reply/reaction totals, counts by reaction,
  and the viewer's current signed reaction reference. Unknown/inaccessible targets
  are omitted. Responses use `Cache-Control: private, no-store`.
- Follow selection, sort, cursors, visibility, moderation and write authorization
  remain on the backend. No client downloads all reactions to count them.
- PostgreSQL groups native replies and deduplicates reactions by target and author.
  Native child bodies/signatures are not materialized in the application to count
  them. Only imported legacy children undergo full provenance hydration.
- Legacy validation batches sources, ancestor rows, histories, signing keys,
  original ownership and current hosted accounts. Original signature, parent,
  source revision, moderation and current authority checks remain in force.
  Per-publication cryptographic/authority work still exists; this is not a claim
  that every legacy read has constant computational cost.
- Read-plane responses expose `Server-Timing: read;dur=...` for server query and
  validation time. This is separate from browser render/network latency.

No persistent statistics cache, summary table, Op projector or signing change is
introduced. The request-local batches cannot retain a prior request's permissions
or viewer selection.

## Validation

- Complete Relay suite: **609 passed**.
- Complete Web suite: **56 passed** (including 8 progressive-loading cases).
- Native targeted regression and progressive-loading suites: **50 passed**.
- Flutter analysis of the changed services/screens/actions and new tests:
  **no issues**. `git diff --check` passes.
- Local PostgreSQL index migration completed successfully.

Tests verify content while metadata/statistics remain unresolved, unknown counts,
retry behavior, late routes/accounts, reaction-write races, viewer isolation,
lock state on first paint, V3 detail response shape, and one-page reply loading.
The backend checks exact aggregate parity, privacy/moderation exclusions, request
bounds and compatibility cursors/order. A 12-publication imported page uses one
batched source lookup and one bounded history lookup. A 24-reply native aggregate
returns at most one result row per database query in the fixture, rather than
returning those 24 full reply bodies to the application.

These are local correctness/query-shape checks, not production latency claims.
Measure first content paint and engagement completion separately after rollout.

## Rollout

1. Apply `20261212000000_index_engagement_targets.exs` using the existing release
   migration mechanism. It creates concurrent partial indexes for `targetId`,
   `parentPostId` and `parent_post_id` on active public interaction rows.
2. Deploy Relay with the new bounded endpoint and opt-in lightweight feed flags.
3. Deploy Web and build/upload the updated native app.
4. Check anonymous and signed-in home/board/detail views, timing headers, actual
   counts, selected reactions and pagination against production data.

Older TestFlight builds remain supported by the default inline-count API. Roll
back clients before Relay; the extra indexes can remain in place during rollback.
The production rollout above is complete for Relay and Web. The native upload is
complete; the App Store submission was subsequently rejected under guideline 1.2.
See `ugc_safety_20261212.md` for the remediation.

### Production release evidence

- GCP project `elix-498805`, region `asia-east1`.
- Cloud Build `03154275-76be-414b-a815-801a6b86afd0`: successful.
- Migration execution `ansible-relay-prod-migrate-dgq7t`: successful. The guarded
  run found only `20261212000000` pending and verified all three indexes with
  `indisvalid=true`. No content/account migration was run.
- Relay revision `ansible-relay-prod-00101-jad`: 100% traffic.
- Web revision `ansible-web-prod-00103-luk`: 100% traffic.
- Exact image digests, prior revisions, scoped build recipe and source hashes:
  `scripts/release/progressive-feed-20261212/`.
- Read-only candidate checks compared 10 targets between lightweight feed + batch
  engagement and the default inline API; all counts and viewer reaction fields
  matched. Home reads, malformed/unknown batch targets, board root filtering,
  V3 content and disjoint reply pagination passed. Web proxy checks passed too.
- All seven Web modules matched the staged SHA-256 hashes. Public `elix.cool`
  returned the deployed route module, `no-store` assets, and lightweight feeds;
  `relay.elix.cool/readyz` returned 200.
- Browser checks in the existing signed-in Chrome profile confirmed home cards,
  three board threads and a discussion with its existing reply and reaction
  totals. No content/reaction write was performed by these checks.
- Measured timings in `smoke-results.json` are individual deployment checks,
  not representative performance benchmarks.

Rollback: route Web to `ansible-web-prod-00100-cam` first, then Relay to
`ansible-relay-prod-00098-rum`. Leave the additive indexes in place. Both images
were built as scoped overlays of those exact previous production images, rather
than publishing all unrelated changes in the working tree.

### TestFlight upload and App Store submission

The release script passed analysis and **71 tests**, then Xcode failed to write
`Library/Caches/org.swift.swiftpm/manifests/ManifestLoading/swoir.dia` with
`Operation not permitted`. The user was given this command to run in a normal
macOS Terminal with the existing Xcode account:

```bash
# Historical command for this build (retired)
# bash /Users/hcchien/code/Ansible/scripts/release/elix_testflight_20261212_progressive.sh
```

The script builds and verifies 1.0.17 (2026121202), checks distribution signing
and production APNs entitlements, then uploads using Xcode. Logs and the verified
IPA go to `deliverables/ios/1.0.17-2026121202/`. Apple processing and TestFlight
availability was subsequently confirmed in App Store Connect: build
`3f1cf437-df95-46b7-a097-fcadce11a16a` (2026121202) was processed and selectable.

App Store submission `de96b45e-26a6-4956-834f-716967735723` now shows **Waiting
for Review** for 1.0.17 (2026121202), submitted at 13:26 Asia/Taipei. All 12
existing localizations were updated, saved and checked again after reloading:
Traditional Chinese, Japanese, Spanish (Spain/Mexico), French (France), English
(Canada/US/UK/Australia), Italian, German and Korean. Release notes focus on UI
redesign, reply/reaction controls and faster content loading. Outdated local-key
claims in the store descriptions were replaced with accurate passkey/hosted
account descriptions. Review notes identify NFC as an existing feature and
explain current sign-up and verification requirements. Existing automatic release
after approval and existing ratings were preserved.

Review record: https://appstoreconnect.apple.com/apps/6792972380/distribution/reviewsubmissions/details/de96b45e-26a6-4956-834f-716967735723

## Constitution Review

This change follows the scoped review in
`docs/superpowers/plans/2026-12-12-progressive-feed.md`. Public reads remain
anonymous and stateless; no private content, identity proof or key is transferred
through the new batch request. Visibility, board policy, moderation, qualification
checks and signed-write authority remain server-side. It makes no claim to close
unrelated constitution compliance gaps.
