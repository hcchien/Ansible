# Web content replies — 2026-12-11

Status: deployed; both services serve 100% production traffic.

## Cause and fix

The mixed feed exposed note/murmur pages that had only a reply list. Add explicit
feed reply links and the existing composer with submission feedback. Reply pages
keep their conversation root instead of using the reply ID as a new thread.

V3 parent resolution only accepted discussion threads. Extend it to note/murmur
roots, preserving thread precedence and rejecting missing, deleted or ambiguous
parents. Existing board policy, current qualifications, locks, ownership, signing
and rate limits still apply. No schema or historic-data changes.

## Scope and validation

- Web full suite: 47 test files passed. Added note/murmur/post composer and real
  UI event-handler tests for submission to the exact conversation root.
- V3 direct-content suite: 7 passed, including signed reply persistence, feed
  reads, notification recipients, missing/deleted/ambiguous roots and board gates.
- Combined direct-content, posting-gate, moderation, notifications and push
  regression run: 51 passed.
- Relay image overlays only `HostedContentStore` on production digest
  `sha256:6cd0426c730d30610dafb1de78a7a68e40193cee3278d86d2465e007d54a9bbc`.
  The module diff from the deployed migration artifact contains only this repair.
- Web stage starts with the deployed feed-parity artifact and updates only
  the reply renderer, data adapter, UI handler and their tests.
- No production test posts or user credential access.
- Candidate API checks: health/readiness HTTP 200; unauthenticated write HTTP
  401; candidate and production explore responses identical (66 items).
- Browser candidate checks: all 50 feed cards expose a reply link; navigating
  to a murmur shows the reply composer with an anonymous login prompt.
- Authenticated note/murmur/post event-handler tests submit to the exact root
  with no board ID, even when unrelated boards are present in the sidebar.

Relay production revision: `ansible-relay-prod-00095-pef` (100%).
Web production revision: `ansible-web-prod-00088-mex` (100%).
Production browser check at `https://elix.cool`: 50 reply links, navigation to
the murmur content page renders the composer/login prompt, no console errors.
Authenticated publication was verified in isolated tests; no real user reply
was published as a production smoke test.

Plan: `docs/superpowers/plans/2026-12-11-web-content-replies.md`.
Release recipe and SHA-256 manifest: `scripts/release/content-replies-20261211/`.

Relay build: `29370d25-3fb7-4a59-b027-dd2b250167b3` (SUCCESS).
Relay source: `gs://elix-498805_cloudbuild/source/1797002284.545036-1cd5b1a7c4174bafba6ac8e5f0066627.tgz`.
Relay digest: `sha256:d83085658d9197cd071b4b825c49ce8abd373ca497a56504153ffd4885624d66`.

Final Web build: `5523c5a4-64c6-477b-a8e0-05fbf42d1af0` (SUCCESS, 47 Web test files).
Web source: `gs://elix-498805_cloudbuild/source/1797002559.88276-46f7ab0c151042cd97ee2888dd71dba6.tgz`.
Web digest: `sha256:c84159e987057adedc3bbd617dd7ad17ad637b992c06a26e591821d539296577`.
The final build also rebuilt the identical Relay module; the already verified
Relay image from the first build remains deployed.

Rollback: Web `ansible-web-prod-00084-jol`, then Relay
`ansible-relay-prod-00092-hib`. No data rollback needed.

Candidate tags removed; both final revisions remain at 100%. Temporary deployment
credential copy removed.
