# Post cards and board context — 2026-12-13

## Constitution Review

Presentation-only update of existing public content. No identity, verification, moderation, storage or publication-policy changes. Board names reuse the existing public directory without per-post API requests.

## Change

Board and personal post cards share content typography and layout. Mixed feeds show the originating board using canonical or legacy board IDs; personal posts have no board label. Board pages retain their existing page context without repeating the board label on every card.

## Validation

The Web regression suite passed. App release analysis and all 93 release regression tests passed. Light and dark phone previews were inspected.

## Rollout

Web overlay includes only `forum_page_renderers.mjs` and `styles.css` on production revision `ansible-web-prod-00114-sir`. Candidate and production checks validate served files and the existing comment permalink API.

App target: 1.0.17 (2026121302). Agent build stopped because the execution environment cannot write Xcode SwiftPM manifest cache diagnostics. The user has been given the release script in build-only mode for execution in a normal macOS Terminal. IPA verification is pending; nothing has been uploaded by this release.

Web deployment completed: `ansible-web-prod-00116-pey` serves 100% of traffic. Cloud Build `1adab963-3aaa-4118-ab53-9e989a366ff9` succeeded. All six candidate and six public-domain checks passed; no HTTP 5xx was observed in the verification query. Rollback revision: `ansible-web-prod-00114-sir`.
