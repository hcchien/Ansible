# TestFlight 1.0.11 (2026091301)

## Constitution Review

The constitution and compliance review were read before release. This patch preserves existing per-content verification evidence when constructing the Following timeline. It does not infer verification from following an author, upgrade unverified content, change key custody, or bypass AppView authority checks.

## Source and validation

- Source: `5a72a2a8`, pushed to `origin/prod`.
- Scope: Following timeline verification default, two regression tests, and version `1.0.11+2026091301`.
- Clean build worktree: `/private/tmp/elix-testflight-1.0.11-2026091301`.
- Ten domain tests passed across `follow_feed_source_test.dart` and `appview_timeline_source_test.dart`; targeted Dart analysis passed.
- Production archive/IPA built successfully. Verified bundle `com.reviz.elix`, exact version/build, profile `Elix App Store Connect`, team `K3X2X4CL3H`, production APNs, `get-task-allow=false`, strict code signature, and compiled production Relay/Issuer/AppView URLs.

## Upload and availability

- Xcode upload completed September 13 at 19:38 Taiwan time: `Upload succeeded`, `Uploaded Runner`, `EXPORT SUCCEEDED`.
- App Store Connect processing completed; the exact build detail is `c21ff822-84d0-4672-835c-156d3ad843c9`.
- Exact-build detail confirms assignment to the internal Elix group (3 testers), which includes the user's existing account. Internal TestFlight availability is verified; device installation is left to the user.
- Traditional Chinese test notes describe the signed-badge regression and distinguish the separate author-checkpoint recovery flow.
- App Store review submission was not changed.

## Device test

Install this exact build, reopen the Following homepage, and inspect the previously missing signed badge on locally verified friend content. Unverified content must remain unbadged. Missing AppView history is a separate confirmed checkpoint issue and requires the author's own device flow.

## Evidence

Local logs: `/private/tmp/elix-1011-domain-tests.log`, `/private/tmp/elix-1011-domain-analyze.log`, `/private/tmp/elix-1011-build.log`, `/private/tmp/elix-1011-upload.log`.
