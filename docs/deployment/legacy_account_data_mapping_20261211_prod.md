# Production account data mapping — 2026-12-11

User-authorized mapping: `hcc129.elix.cool` to `hcchien`.

- Project/region: `elix-498805` / `asia-east1`.
- Verified database: `ansible_relay_prod` (Cloud SQL instance `elix-dev`).
- Target DID: `did:elix:zr7ou5q4zw5jhhuvglya64bf5vtoyxbjkvrnhmxn3catxebwtxmwa`.
- Expected source DIDs: `did:elix:5smknmtlodh7pomzg7iuibhfwq` and
  `did:elix:zpnlx2uiytmxez36mrerz7jkehpdfpilbk445fvihlkfyowfindsa`.
- Pre-migration production revision: `ansible-relay-prod-00086-wev`, 100% traffic.
- Original image: `sha256:b3d6171e3668fb54eb5d55b71758749efdc123bc6713225bed5ed7be5de94aba`.
- Cloud SQL backup `1796990810510`: SUCCESSFUL, completed at
  `2026-12-11T12:08:21.856Z`.
- Final local validation: 42 targeted tests and 592 full Relay tests passed.

## Release artifact

The allowlisted patch is based on the exact production image. It contains only
eight mapping/reader/writer modules, the mapping-table schema migration, and
build metadata; no other worktree changes or credentials were uploaded.

- Build: `69760fb5-5aab-4d2a-8b3c-9f9e6f2e47f3`, SUCCESS.
- Image: `sha256:c17f1a1e298161a9062f933320159226c51163d684b022fe9024ccf56eb70adb`.
- Source: `gs://elix-498805_cloudbuild/source/1796991566.812171-cb18d37eed2c4972886dd03bb478684c.tgz`.
- Source manifest SHA-256: `3b220dd8ae0b465ef0b418d48fa241008ce5f2945992ed880ecc55749dfe1ad9`.
- Final revision: `ansible-relay-prod-00089-hip`.

## Read-only baseline

Execution `ansible-relay-prod-migrate-hf6lz` verified the database name and target
handle/custody. No connection string or key material was read into the report.

- Source Ops: 119; aggregate snapshot MD5 `5e374a117e08e1ae831786d2582a0be6`
  (database row comparison checksum, not a signature or security claim).
- Latest source reaction rows: 27 insert states.
- Latest follow rows in the legacy public view: 6 insert and 2 delete states;
  migration itself folds full history by signer/entity, since this view can
  collapse multiple followers of the same target.
- Previously linked target content: 35 comments, 14 ideas, 3 notes, 7 posts,
  5 threads (64 total).
- Public Explore: 66 items, no additional page. Entity IDs, authors, dates and
  payload hashes were recorded for post-deployment comparison.

## Rollout status

Schema execution `ansible-relay-prod-migrate-gc49x` successfully applied
`20261211000000`. The first dry run was not applied: it exposed V2 federated
follow visibility and reaction UI category aliases missing from the importer.
Read-only diagnostic execution `ansible-relay-prod-migrate-zcffj` confirmed:

- All 12 follow Ops (including two deletes) have valid proofs and federated
  visibility. Eight insert Ops are from the sources; two are incoming.
- 20 reactions have readable targets: 9 ideas, 3 notes and 8 comments.
- 4 reaction rows contain only reactionType, without a signed target.
- 3 other reactions point at currently unreadable targets.

Compatibility corrections preserve federated visibility, original reaction
payloads and signatures, and require a unique compatible target. Missing or
unreadable targets remain excluded.

Final dry run `ansible-relay-prod-migrate-ffmql`:

- Fingerprint: `d0b52b8f03d261fa849002283cf274c776f1aabd35537bf8e646ef7b08bec344`.
- 20 reaction publications, 8 outgoing follow states, 10 follow projections.
- 64 already-owned records, 2 deleted, 6 not-current-public records, 4 reactions
  missing target metadata. Outside scope: 2 profiles and 2 follow grants.
- Preview Explore: 66 items, no additions/deletions, unchanged authors, dates,
  provenance and payload hashes compared with the original production snapshot.

Production traffic switched to `ansible-relay-prod-00089-hip` (100%).
Apply execution `ansible-relay-prod-migrate-h4lc4` succeeded with the exact
reviewed fingerprint and counts. Temporary preview tag was removed. The normal
migration job retains `eval AnsibleRelay.Release.migrate()` as its default;
account apply was a one-execution override only.

## Completed verification

Verification execution `ansible-relay-prod-migrate-9svtx` succeeded:

| Check | Result |
| --- | --- |
| Mapping receipts | 2 sources, exact expected target and fingerprint |
| Original source Ops | 119, unchanged snapshot checksum |
| Current signed target records | 92; all signatures valid |
| Content records | 84; all pass current content checks |
| Newly mapped reactions | 20; all present in their thread feeds |
| Outgoing follow state | 6 active, 2 cancelled; federated visibility retained |
| Incoming followers | 2, retargeted to the V3 DID |
| Old source aliases in derived graph | 0 |
| Repeat command | already_completed; no replay |
| Public Explore after apply | 66, unchanged IDs/authors/dates/provenance/payload hashes |
| Production revision | ansible-relay-prod-00089-hip, 100% traffic |

Previously linked content remains: 35 comments, 14 ideas, 3 notes, 7 posts and
5 threads. Exclusions remain stored in the original Ops: 4 reactions have no
signed target metadata; 3 reactions and 3 other content records fail current
public-read eligibility; 2 content records are deleted. The profile and follow
grant records remain outside this data ownership migration. No authentication,
credential or access grant was transferred.

The production migration is complete for the eligible one-time snapshot.
Any later recovery of missing target metadata or newly public legacy content
requires a separate explicit reconciliation; rerunning this command will not
overwrite current V3 choices.
