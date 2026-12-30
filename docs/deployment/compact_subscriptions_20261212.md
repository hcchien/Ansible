# Compact subscription controls — 2026-12-12

> 更新：此文件為歷史紀錄。文中舊的 TestFlight 腳本 `elix_testflight_20261212_compact_subscriptions.sh` 已移除（可從 commit `59cefe03` 查閱）。目前請使用 `scripts/release/elix_testflight.sh`，預設只建置；參見 [iOS TestFlight 發布](ios-testflight.md)。

## Scope

Presentation-only update to board directory/detail subscription controls on Web and App: compact plus/Subscribe and check/Subscribed states, subtle selected tint, and preserved touch targets. No backend or database migration is needed. No identity, storage or authorization behavior changed.

## Validation

- Web suite passed (50 test files) after the UI update.
- App release analysis passed; 87 regression tests passed.
- Light/dark phone captures were inspected; native labels preserve theme font fallbacks.

## Web rollout

Cloud Build `d43ea4f8-ef9c-4005-9de1-b846d9170f7f` succeeded. The image overlays only `forum_page_renderers.mjs`, `styles.css`, and `web_i18n.mjs` on the previous production image.

Production revision: `ansible-web-prod-00110-fes`, serving 100% of traffic. All 16 candidate and 16 public-domain checks passed, including hashes of the seven subscription-related assets, cache headers, public board/feed reads and unauthenticated rejection of private subscription APIs. No HTTP 5xx was observed in the new revision at verification time. Evidence is recorded in `scripts/release/compact-subscriptions-20261212/`.

Rollback target: `ansible-web-prod-00108-puv`.

## App

Prepared build **1.0.17 (2026121206)** using `scripts/release/elix_testflight_20261212_compact_subscriptions.sh`. The agent build stopped when Xcode could not write SwiftPM manifest diagnostics to its cache (`Operation not permitted`). The user completed `--build-only` in a normal macOS Terminal. IPA export and production signature verification succeeded and were independently repeated by the upload-only script. The agent upload failed because Xcode could not read Apple account credentials (`missing Xcode-Username`; `exportArchive Failed to Use Accounts`). This build has not been uploaded; run the same script with `--upload-only` in the normal macOS Terminal.
