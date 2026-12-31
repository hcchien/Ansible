# Card label and report icon rollout — 2026-12-12

> 此文件為歷史紀錄。文中舊的 TestFlight 腳本 `elix_testflight_20261212_card_icons.sh` 已移除（可從 commit `59cefe03` 查閱）。目前請使用 `scripts/release/elix_testflight.sh`，預設只建置。參見 [iOS TestFlight 發布](ios-testflight.md)。

The native shared V3 thread card no longer shows the redundant Discussion
type label. Tapping the card still opens the detail view; reply/reaction icons
and counts remain. Web report controls now use a flag icon with localized
title and accessible name, keyboard focus styling, and the existing report
form. The summary retains native details keyboard behavior and a 44px target.

## Web production

- Project `elix-498805`, region `asia-east1`.
- Cloud Build `70fe0f8e-8c43-470d-ae05-8b980b83f1e7`: SUCCESS.
- Revision `ansible-web-prod-00106-lip`: 100% traffic.
- Image `asia-east1-docker.pkg.dev/elix-498805/ansible/ansible-web@sha256:236a8d3a47f1aeba5c984b2e381d37617abb7e150752bb1cbe53e0ab9505b084`.
- Exactly two presentation files overlaid on the previous production image:
  `forum_page_renderers.mjs` and `styles.css`. No backend or database change.
- All 49 Web test files completed successfully. Candidate and `https://elix.cool`
  returned HTTP 200 for the homepage and both changed assets. Asset SHA-256
  hashes matched the staged sources; both are served with `Cache-Control: no-store`.
- Recipe, manifest, release state and checks: `scripts/release/card-icons-20261212/`.
- Rollback: route Web traffic to `ansible-web-prod-00103-luk`.

## Native release

Previous build 1.0.17 (2026121203) was successfully uploaded at 19:39 Asia/Taipei,
as verified from its upload log and IPA bundle metadata. This update uses
**1.0.17 (2026121204)**. The release script's 27-file Flutter analysis and all
83 regression tests passed.

The agent's archive attempt could not write the Xcode SwiftPM cache. The user
then completed the normal-Terminal build and upload at **19:57 Asia/Taipei**.
The upload log records `Upload succeeded` and `EXPORT SUCCEEDED`; Apple reports
the package is processing. IPA and archive bundle/version/team metadata match,
and the IPA hash is recorded in `ios-verification.json`. Internal TestFlight
group availability has not yet been verified. Final release state is recorded
in `scripts/release/card-icons-20261212/release.json`.

```bash
# Historical command for this build (retired)
# bash /Users/hcchien/code/Ansible/scripts/release/elix_testflight_20261212_card_icons.sh
```

The script validates the IPA and archive version, bundle ID, signing team and
entitlements before upload. Apple processing/internal group availability must
be verified separately from upload completion. No App Store resubmission is
part of this rollout; the UGC physical-device recording gate still applies.
