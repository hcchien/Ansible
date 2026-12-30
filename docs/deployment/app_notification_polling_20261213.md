# App notification polling — 2026-12-13

> 更新：此文件為歷史紀錄。文中舊的 TestFlight 腳本 `elix_testflight_20261213_notification_polling.sh` 已移除（可從 commit `59cefe03` 查閱）。目前請使用 `scripts/release/elix_testflight.sh`，預設只建置；參見 [iOS TestFlight 發布](ios-testflight.md)。

Version: 1.0.17 (2026121304), bundle com.reviz.elix.

Native App now polls notifications on a five-minute interval, configured through ANSIBLE_NOTIFICATION_POLL_INTERVAL_MS in production.json / dart-define. Session initialization does not fetch notifications. Background lifecycle pauses polling; resuming restarts the interval without an immediate fetch. Explicit notification-page entry and APNs wake remain immediate. Busy refreshes cannot overlap; disposal cancels the timer and existing epoch/token checks reject stale results after account changes.

API-only changes remain compatible with previous App versions. This rebuild is required to ship the native polling behavior.

Validation: Flutter analysis passed (29 files), release regression suite 95 tests passed, additional fake-clock/default interval/lifecycle/disposal and simultaneous refresh checks passed. Signed production IPA metadata, team, production APNs and distribution entitlements verified.

Artifact: deliverables/ios/1.0.17-2026121304/Elix.ipa
SHA256: d5ade8654faa84a5e038270eb1be9b2e772055d0478df85ccc25f1d7a2ca7159
Release script: scripts/release/elix_testflight_20261213_notification_polling.sh

Web/API redeployed using the same verified image digests; Cloud Run reused revisions ansible-web-prod-00120-maq and ansible-relay-prod-00109-rez, each at 100%. Live runtime config remains 300000 ms and unauthenticated notification requests return 401.

Upload status: Xcode reported Upload succeeded and EXPORT SUCCEEDED. Apple has accepted the upload for processing; processing completion and availability to TestFlight groups have not been independently verified. Upload evidence: deliverables/ios/1.0.17-2026121304/upload.log.
