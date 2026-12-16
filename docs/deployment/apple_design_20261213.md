# Apple-inspired design release — 2026-12-13

## Constitution Review

Presentation-only release of the design recorded in
`docs/design/2026-12-13-apple-design.md`. Public reading, identity custody,
verification tiers, posting eligibility and moderation policies are preserved.
No backend deployment or database migration is included.

## Web

Production `https://elix.cool` now serves revision `ansible-web-prod-00118-zif`
at 100% traffic. Cloud Build `fe53e67d-2930-4e3a-9a13-2f1028fd1ba7` succeeded.
The overlay contains only `styles.css`, `forum_page_renderers.mjs` and
`forum_shell_renderer.mjs`, based on previous production revision
`ansible-web-prod-00116-pey`. That revision remains the rollback target.

The full Web suite passed. Seven candidate and seven public-domain probes
passed, including exact asset hashes, cache headers and the existing public
comment API. The production board page was visually inspected in a browser.
No HTTP 5xx appeared in the verification query for the new revision.
Evidence and source hashes: `scripts/release/apple-design-20261213/`.

## App

Target: 1.0.17 (2026121303), production configuration, build-only.
Release analysis and all 95 release regression tests passed. The new layout
tests now explicitly await session restoration, so they also pass without
screenshot I/O; the compact check uses a 320px window and 2× text size.
Archive/export completed. The release verifier confirmed the matching archive
and IPA, bundle ID `com.reviz.elix`, version/build 1.0.17 (2026121303), distribution
signature, team `K3X2X4CL3H` and production APNs entitlement. IPA:
`deliverables/ios/1.0.17-2026121303/Elix.ipa`. Artifact checksum and verification log
are under the release evidence directory. On the user’s subsequent request, TestFlight upload succeeded at 22:49:47 Asia/Taipei on 2026-12-13. Xcode confirmed `Upload succeeded` and `EXPORT SUCCEEDED`; Apple reported that the uploaded package is processing. Internal tester availability is not yet confirmed. Upload evidence: `scripts/release/apple-design-20261213/ios-upload.log`.
