# Account board subscriptions — production release, 2026-12-12

> 更新：此文件為歷史紀錄。文中舊的 TestFlight 腳本 `elix_testflight_20261212_subscriptions.sh` 已移除（可從 commit `59cefe03` 查閱）。目前請使用 `scripts/release/elix_testflight.sh`，預設只建置；參見 [iOS TestFlight 發布](ios-testflight.md)。

## Result

Account subscription preferences are shared by Web and App. Directories distinguish subscribed and other boards; directory and board-detail buttons subscribe/unsubscribe. The private authenticated home feed combines followed authors and subscribed public board roots. Public reading and posting eligibility are unchanged. Legacy V2 device-local subscriptions are not automatically imported.

## Production

- Project `elix-498805`, region `asia-east1`.
- Successful Cloud SQL backup: `1797079542100`, instance `elix-dev`.
- Migration `20261212000001`: applied to `ansible_relay_prod`; primary key, both cascading foreign keys, NOT NULL columns and board index verified. The new table initially contained zero subscriptions.
- Successful guarded verification execution: `ansible-relay-prod-migrate-t7fl8`.
- Successful preference verification execution: `ansible-relay-prod-migrate-7nclq`. Subscribe, duplicate subscribe and unsubscribe ran inside a transaction that was rolled back; existing preferences remained unchanged. No test account/session/publication was created.
- Final Cloud Build: `fcf3493e-2cef-4473-9b29-2483a280fb2f`.
- Relay: `ansible-relay-prod-00107-xey`, 100% traffic.
- Web: `ansible-web-prod-00108-puv`, 100% traffic.
- Digests, source manifest and probe records: `scripts/release/board-subscriptions-20261212/`.
- The migration job now points at the final release image and its normal `AnsibleRelay.Release.migrate()` command. Diagnostic execution arguments were execution-specific.

Only the five subscription-related backend modules, their OTP release metadata/boot lists, the additive migration and seven Web assets were overlaid on the previous production images. The seven Web source diffs were compared with the live previous deployment before rollout. No unrelated working-tree changes were deployed.

## Validation

- Backend full suite: 618 passed.
- Web: all 50 test files passed, including subscription controls and account isolation.
- Native release script: analysis passed; 87 tests passed.
- Candidate Relay and Web probes passed before each traffic switch. Public-domain checks cover health/readiness, public boards, lightweight feed, board root filtering, engagement statistics and rejection of anonymous access to private subscription/home endpoints.
- All seven served Web assets match the release sources and use `Cache-Control: no-store`.
- `https://elix.cool` is present in production `WEB_ALLOWED_ORIGINS` for cookie-authenticated subscription writes.
- Final-revision HTTP 5xx log query returned zero entries during rollout checks. This is a bounded release observation, not continuous monitoring or a performance benchmark.
- No live user session was used to click the signed-in production UI. Authenticated UI/state/authorization behavior is covered by the regression suites and transactional deployed-context verification.

## Resolved before traffic switch

The first migration execution (`ansible-relay-prod-migrate-wlvvc`) created the table and index successfully, then its verification rejected PostgreSQL 18's additional `n` (NOT NULL) constraint rows. Validation now checks primary/foreign keys and NOT NULL columns explicitly. The successful rerun found no pending migrations, confirming that DDL was not repeated.

The first backend preview (`ansible-relay-prod-00106-kol`) received no production traffic. Its new endpoint failed because an embedded OTP release preloads modules from boot instructions; extending `.app` metadata alone was insufficient. The final image updates the existing boot instructions and embedded application module lists while preserving the rest of the release. Its endpoint and deployed-context checks passed before promotion.

## App

**1.0.17 (2026121205)** was built in the user's normal Terminal after the agent's Xcode archive attempt was denied access to the SwiftPM cache. The exported IPA and archive were independently verified for bundle ID `com.reviz.elix`, matching version/build, team `K3X2X4CL3H`, production signature and APNs entitlement.

- IPA: `deliverables/ios/1.0.17-2026121205/Elix.ipa`.
- SHA-256: `1288ca6818fdfba3a40b4b7144aa23b9336e173dc116f08e698e596d7f110b46`.
- Script: `scripts/release/elix_testflight_20261212_subscriptions.sh`.
- Build-only and verification-only modes completed. TestFlight upload succeeded in the user's Terminal at 21:12:19 Asia/Taipei; Apple reported the package was processing. Internal group availability has not yet been verified. No App Store resubmission was performed.

## Rollback

Restore Web traffic to `ansible-web-prod-00106-lip`, then Relay to `ansible-relay-prod-00104-ced`. Leave the additive subscription table intact so any user selections remain available. Older clients retain the previous public/follow feed behavior.

## TestFlight upload attempt

The upload-only script reverified build 2026121205 and its production signature. The initial agent upload attempt stopped with `exportArchive Failed to Use Accounts`; Xcode could not load the Apple account credentials (`missing Xcode-Username`). The subsequent user Terminal upload succeeded: `deliverables/ios/1.0.17-2026121205/upload.log` records `Uploaded package is processing`, `Upload succeeded`, and `EXPORT SUCCEEDED` at 21:12:19 Asia/Taipei.

## Follow-up compact subscription controls

Web and App source now use a compact outlined plus/Subscribe control, switching to a tinted check/Subscribed state. The visible control is approximately 28 pixels high, with a larger touch target (Web 44px, App 48 logical pixels). Both board directory and detail views share the same control. Loading, retry, login and toggle behavior remain intact. This visual-only follow-up is not included in build 2026121205 or the production Web revision above; it needs a subsequent release.
