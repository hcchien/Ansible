# Comment permalink fix — 2026-12-13

## Cause and change

The feed generated `/content/comment/:id` URLs, but the Web route parser accepted only note and murmur. Unknown content routes fell back to the home feed. Allow thread, post and comment in the existing content route, preserving the exact type/ID and public-read behavior. The reported comment exists in the current V3 API; its legacy V1 endpoint returns 404, which does not affect the progressive V3 path.

## Constitution Review

Routing-only repair of existing public content access; no identity, storage, verification or publication-policy change. Existing constitution and compliance review remain applicable without new exceptions.

## Validation

Full Web suite passed. Regression tests cover all five content types and the reported comment permalink through the page controller, current-content API and renderer, asserting no home-feed request and no duplicated root in replies.

## Rollout

Overlay only `page_routes.mjs` on previous production revision `ansible-web-prod-00112-ros`. Candidate and public-domain checks verify served source hashes, caching and the exact comment from the V3 API. No App binary or backend migration is required.

Production revision `ansible-web-prod-00114-sir` serves 100% of traffic. Cloud Build `18a730b1-3ad2-4925-8298-12303a538cd4` succeeded. All five preview and five public-domain checks passed. No HTTP 5xx was observed for this revision during verification.
