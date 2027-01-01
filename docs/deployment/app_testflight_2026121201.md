# TestFlight 1.0.17 (2026121201)

> 此文件為歷史紀錄。文中舊的 TestFlight 腳本 `elix_testflight_20261212_engagement.sh` 已移除（可從 commit `59cefe03` 查閱）。目前請使用 `scripts/release/elix_testflight.sh`，預設只建置。參見 [iOS TestFlight 發布](ios-testflight.md)。

Status: release preparation and validation complete; archive/export/upload
blocked by the execution environment. No new IPA or Apple upload is confirmed.

Includes native engagement parity: shared home/board cards, icon-only reply
counts, reaction counts and selection, toggle-off/switch gestures, no separate
remove action, and the detail reply composer with account-switch protection.

Validation: release script static analysis (18 items) reports no issues;
65 regression tests pass. The script verifies the IPA and archive bundle ID,
version, build, signing team, production APNs entitlement, and distribution
signature before allowing upload.

The first build stopped because Xcode could not write SwiftPM diagnostics under
the user's Library cache. Sandbox escalation was rejected by the configured
approval policy. A separate attempt using supported workspace-local package,
derived-data and module caches still failed to open the Xcode workspace in
this environment. No signing or package validation was disabled.

Resume in normal macOS Terminal:

```sh
# Historical command for this build (retired)
# bash /Users/hcchien/code/Ansible/scripts/release/elix_testflight_20261212_engagement.sh
```

The command rebuilds from the current source as 1.0.17 (2026121201), verifies
the matching archive/IPA, and uploads using the existing Xcode Apple account.
Logs and the verified IPA are stored under `deliverables/ios/1.0.17-2026121201`.
Do not use `--upload-only` until a matching new archive and IPA exist.
