# Explicit legacy author account link

## Constitution Review

The user explicitly requested linking public content by `hcc129.elix.cool` to
the existing V3 `hcchien` account. Resolve and pin both DIDs; matching names
alone never authorizes a link. This operator-only migration is not exposed as
an HTTP account-claim API. It does not change either account's keys, custody,
credentials, qualifications, board ownership or login privileges.

Create a new hosted publication version with the same entity, content,
publication time and relationships, signed by the destination account. Its
signed `legacy_source` records the original author, exact operation document,
signature and public key, and explicitly labels the user-requested operator
link. Original Ops remain intact. Historical signatures are never relabeled
as signatures from the destination account. The current record belongs to the
destination account and ordinary future edits enforce that account's current
qualifications and board policy. No qualification is copied from the old DID.

Only already-adopted, currently public eligible content is in scope. Continue
checking source deletion, visibility, parent and moderation restrictions until
the destination account makes an ordinary new V3 edit. Private/local content
stays excluded. No PII, nullifiers, credentials or private keys are exported.

## Execution

- Verify exact source and destination DIDs and affected counts.
- Test a bounded transactional dry-run/apply path with snapshot fingerprints.
- Back up, deploy the compatible reader, dry-run, apply the exact fingerprint.
- Confirm ownership, target timeline, source provenance, unchanged dates and
  relationships, and idempotence; preserve a count/fingerprint audit report.

## Validation and production checkpoint

- 571 Relay tests passed, including six new account-link tests covering exact
  identity matching, signed provenance, unchanged dates, two historical DIDs in
  one transaction, stale-fingerprint rejection, idempotence, privacy/parent/board
  restrictions, signature tampering, current target qualifications and V3 edits.
- Cloud SQL backup `1796965634385`: SUCCESSFUL.
- Exact source DIDs: `did:elix:5smknmtlodh7pomzg7iuibhfwq` and
  `did:elix:zpnlx2uiytmxez36mrerz7jkehpdfpilbk445fvihlkfyowfindsa`.
- Target: `hcchien`, `did:elix:zr7ou5q4zw5jhhuvglya64bf5vtoyxbjkvrnhmxn3catxebwtxmwa`.
- Source archive SHA-256: `7a61552d8b6f45e1dce8db8ea68b6fc97343dbc754ab8560b76f544c65a3c2e6`.
- Build `8c93656c-2972-4898-8da2-7e3024a7f2c7`: SUCCESS.
  Image digest `sha256:dfae6df2cb172176f503d9a66ee80c6d8c2e52a0d91ffe92c65b5a4907dbc1a5`.
  Reviewed four-module patch against pinned production dependencies; no broad worktree deployment.
- Dry-run `ansible-relay-prod-migrate-nv58v`: 64 eligible, 0 skipped,
  0 already linked: 14 murmur/ideas, 3 notes, 5 threads, 7 posts, 35 comments.
- Apply fingerprint: `e5a151244ac5022e2f3fc1b58871e5d0c39896a978a0aa532089ac56c561f04b`.
- New revision `ansible-relay-prod-00084-tel` passed pre-link public Feed smoke check (66 items).
- Apply `ansible-relay-prod-migrate-7s2wt` completed successfully at
  `2026-12-11T05:19:46.683669Z`: 64 linked, 0 skipped, exact dry-run fingerprint.
- Post-apply verification found 13 valid records hidden by DateTime structural
  equality (source millisecond precision versus database microsecond precision).
  Diagnostic `ansible-relay-prod-migrate-r95k7` confirmed every affected timestamp
  represented the same instant. Changed the guard to `DateTime.compare/2`; the
  millisecond fixture reproduced the failure before the fix; 571 tests passed after.
  This fix did not rewrite or re-link any data.
- Corrected archive SHA-256:
  `b231caeb622c01ed14811e663fbf3fa3f054d5cefb10349598d67af918cef217`.
  Build `dcbe22d1-52f7-48ab-aefc-a9d5d333488a`: SUCCESS.
  Final image: `sha256:b3d6171e3668fb54eb5d55b71758749efdc123bc6713225bed5ed7be5de94aba`.
- Final production revision `ansible-relay-prod-00086-wev`: 100% traffic,
  temporary `account-link` tag removed. Migration job uses the same final image;
  eval overrides were per-execution, with its normal migration command unchanged.
- Final verification `ansible-relay-prod-migrate-kndqt` completed successfully at
  `2026-12-11T05:26:08.111184Z`: 64 linked rows, all 64 original-source and target
  proofs valid, all handles `hcchien`. Current payloads, dates, board and parent
  relationships were checked by the guarded reader.
- Idempotence: 64 already linked, 0 eligible, 0 skipped. Empty candidate fingerprint:
  `0a40a7676c4a1d13cde74284c14f49eba1d096a810b3f3700acd937304bd7c13`.
- Final `https://elix.cool/api/v1/explore?limit=100` returned 66 items, including
  all 29 linked feed items (14 ideas, 3 notes, 5 threads, 7 posts). Compared with
  pre-link response: exact same entity set, payloads, dates and relationships.
  The remaining 35 linked comments passed the full database reader/proof check.
- Browser verified historical board authors now link to target DID, and the target
  public profile shows all 22 top-level publications (14 ideas, 3 notes, 5 threads).
- No original Ops, credentials, account keys, qualification grants or board ownership
  were changed. Only the explicitly requested adopted public content was linked.
