# One-time V2 handle to V3 account data mapping

## Constitution Review

This is an explicit operator-run, user-authorized data migration, not a login,
identity-proof, credential-transfer or account-claim API. Inputs are the exact V2
handle and V3 account DID (or hosted account UUID). A dry-run resolves all matching
historical DIDs and binds the source set, destination, current state and consent
reference into a fingerprint. Apply requires that fingerprint. Handle equality
alone never triggers an automatic transfer. Existing self-custody keys and signed
Ops stay intact; the destination remains explicitly hosted custody.

Scope is currently public thread/post/comment/murmur/note/context_note content,
reactions (including legacy repost reactions), and public/federated follow relationships.
Private, encrypted, followers-only, unlisted, deleted or invalid publications are
excluded with counts. Profile records resolve the source handle; they do not
overwrite the V3 profile or handle. Credentials, keys, sessions, qualifications,
nullifiers, board ownership, moderation authority, votes/ratings and private or
unsynced device data are not transferable by this command. Other legacy entity
types are reported as outside scope, never silently reassigned.

Publications retain entity IDs, original dates and source proofs. A new hosted
signature labels the operator link and uses the destination's current tier, not
the old account's qualifications. Existing legacy-reader visibility, authority,
parent and moderation gates remain in force for content and reactions. The
existing compliance review's unrelated gaps remain open.

## Execution and conflict policy

- One bounded transaction, locks shared with normal writers, dry-run with no
  writes, fingerprint-checked apply, immutable completion records per source DID.
- Adopt and link eligible public content in the same transaction. Previously
  linked publications and ordinary V3 edits are preserved.
- Reactions: one winner per destination and target, prefer any existing V3
  choice; otherwise use the latest V2 operation across source DIDs. Deletions
  and invalid latest states cannot resurrect earlier reactions. Since existing
  V3 reaction tombstones discard their target, an unidentified V3 tombstone
  conservatively blocks legacy reaction import and is reported explicitly.
- Follows: fold by author plus entity (the public read view is not safe for
  follows shared by multiple authors), verify all source signatures and current
  authority, preserve V3 decisions including tombstones, deduplicate, remove
  self-follows. Migrate outgoing ownership with signed source provenance.
- Incoming follows change only the derived graph target. Never re-sign another
  person's operation. A separate, non-authorizing target-alias mapping supports
  future follow/unfollow through either old or new target DID. It is never used
  for authentication, write ownership, qualification or private-data access.
- Completion is a one-time snapshot. Reruns return the stored report and never
  replay old data over subsequent V3 edits/unfollows. A source cannot map to a
  different destination, and mapping chains/cycles are rejected.

## Validation

Cover multi-DID resolution, all supported content types, reaction target/thread
metadata, incoming/outgoing follows, duplicate and deleted choices, immutable
source signatures, private/invalid/frozen sources, stale fingerprints, atomic
rollback, mapping conflicts, later V3 edits/unfollows and idempotent reruns.
Production execution requires a database backup and deployment of the schema
and compatible follow readers/writers before the dry-run/apply command.

## Implementation checkpoint

- Added the parameterized Release entry point and shell wrapper, completion
  receipt schema, follow target aliases, and 21 integration regression cases.
- Application, schema migration and regression test modules compile. Existing
  unrelated compiler warnings remain. Shell syntax and argument forwarding,
  dry-run/apply selection, fingerprint validation and literal-input checks pass.
- Database verification completed on 2026-12-11 (Asia/Taipei) after local
  connectivity became available. Used the existing `hcchien` PostgreSQL role
  and a dedicated `elix_account_mapping_test` database; the default `postgres`
  role does not exist on this workstation. All schema migrations, including
  `20261211000000`, applied successfully.
- First execution identified two fixture errors: multiple synthetic identities
  shared a unique nullifier, and the hosted Op compatibility fixture called the
  publication signer instead of `sign_op/2`. Fixed both without relaxing any
  assertions or production validation.
- Production dry-run identified V2 compatibility cases: federated follow
  visibility and reaction categories (`thread` for idea/note, `post` for comment).
  Added explicit alias resolution with unique-target validation and retained
  original signed payloads and relationship visibility. Missing reaction target
  metadata is separately reported, never inferred from unsigned context.
- Targeted migration, legacy content, V3 CRUD and read-plane tests: **42 passed**,
  including all 21 new mapping cases. Full Relay suite: **592 passed**.
  The [runbook](../../deployment/legacy_account_data_mapping.md) contains the
  reproduction commands.
- Production backup, schema, deployment and data outcomes are recorded in the
  [production report](../../deployment/legacy_account_data_mapping_20261211_prod.md).
