# Legacy public content adoption into V3

## Constitution Review

Adopt existing public publications, without changing identity custody or author
ownership. Keep raw signed operations and their signatures intact in the legacy
store. The adopted current payload is explicitly a derived legacy read model,
not a new Relay-signed publication. Recheck signatures before adoption, preserve
author IDs, and never match accounts by handle. No credentials, private/local
data or nullifiers are transferred. Existing current-public access, authority,
deletion, moderation and parent gates remain authoritative for adopted rows.
No verification upgrades, ranking weights or new access grants are introduced.

## Implementation

- Add a bounded, transactional and idempotent dry-run/apply command. It enumerates
  legacy latest-revision rows, adopts only currently public eligible content and
  skips existing V3 entities, deleted records, protected data and invalid proofs.
- Canonicalize board IDs and reply relationships in separate read metadata;
  retain signed payload bytes unchanged. Translate legacy `body` into the current
  presentation `content` field. Preserve publication time rather than import time.
- Mark adopted records with a dedicated legacy signature format. Recheck the
  legacy source on reads, failing closed after a subsequent source mutation,
  parent deletion, authority change or board-policy restriction. V3 native
  publications continue to read directly from current storage.
- Deploy the reader guard before running adoption. Back up production, dry-run,
  bind apply to the dry-run fingerprint, then verify public feed, board feeds,
  representative direct links and idempotence. Keep original rows untouched.
- Tests use an isolated local database and synthetic signed identities.

## Validation checkpoint

- Isolated database: `elix_legacy_migration_test_20261211` on local PostgreSQL.
- 9 new migration tests and targeted legacy/V3 regression tests passed (24 total).
- Full Relay suite passed: 565 tests. Existing unrelated compiler warnings remain.
- Production adoption completed: 138 rows (44 ideas, 9 notes, 5 threads,
  8 posts and 72 comments). Scanned 154; skipped 2 deleted and 14 not currently public.
- Dry-run fingerprint: `efa39e012b2ef26a5ead4bac5ddb6a1997dbaa4d00405534a34abf2c62836eac`.
  Apply execution: `ansible-relay-prod-migrate-75r8w`; idempotence execution
  `ansible-relay-prod-migrate-7sff9` confirmed 138 already present, 0 eligible.
- Backup `1796963377352` succeeded. Embedded release boot preload was corrected
  in build `253564eb-ea35-432c-99ce-53d6659a7a8e`; production revision
  `ansible-relay-prod-00082-guj` served the corrected reader before account linking.
- Public API verified 66 feed items; board 298/369/1379 returned 8/3/2 items.
  Browser verified a historical thread and its reply. Original Ops remained intact.
- Unsynced local-device content is outside this server migration.
