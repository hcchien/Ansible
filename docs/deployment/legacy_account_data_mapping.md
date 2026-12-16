# One-time V2 account data mapping

Deploy the new Relay code and database migration
`20261211000000_create_legacy_account_mappings` together. Take a database backup
before applying a production mapping. This is an operator command, not an HTTP
endpoint; use only with the account holder's explicit request.

The two mapping parameters are the exact V2 handle (including its domain if
present) and the V3 DID or `hosted_accounts.id` UUID. Add a short consent/ticket
reference for the audit record. The destination handle is kept unchanged.

From an OTP release directory, dry-run:

```bash
bash /path/to/scripts/migrations/map_legacy_account_data.sh \
  'old.elix.cool' 'did:elix:DESTINATION' 'user-request-TICKET'
```

Inspect `source_dids`, `target_did`, `publications`, `outgoing_follows`,
`follow_projections`, `skipped` and `outside_scope`. The handle may resolve to
multiple historical DIDs: inspect the complete list. No rows are changed by a
dry-run. The fingerprint binds the resolved identities and data snapshot.

Apply the reviewed snapshot using the returned fingerprint:

```bash
bash /path/to/scripts/migrations/map_legacy_account_data.sh \
  'old.elix.cool' 'did:elix:DESTINATION' 'user-request-TICKET' \
  --apply 'FINGERPRINT_FROM_DRY_RUN'
```

Set `RELAY_RELEASE_BIN` if the release executable is not `bin/ansible_relay`.
The same API is available for a one-off Cloud Run Job:

```elixir
AnsibleRelay.Release.map_legacy_account_data(
  v2_handle: "old.elix.cool",
  v3_id: "did:elix:DESTINATION",
  consent_ref: "user-request-TICKET"
)
```

Add `apply: true, expected_fingerprint: "..."` only for apply. A stale snapshot
aborts the entire transaction; dry-run again. The command never uses a supplied
handle as evidence for login or credential ownership. Completion receipts are
immutable per source DID. Reruns return `already_completed` and the original
report without restoring older states over subsequent V3 changes. Late V2 writes
are not continuously synchronized to the new account.

Supported data and exclusions are specified in
[the implementation plan](../superpowers/plans/2026-12-11-legacy-account-data-mapping.md).
In particular, profile records resolve source handles but do not overwrite the
V3 profile; credentials, privileges and private data are not transferred. The
operation may complete with reported exclusions; it does not claim every stored
row was migrated. Existing V3 reaction tombstones with missing target metadata
block legacy reaction import rather than restoring an explicitly removed choice.

V2 follow/unfollow records using `visibility: federated` are supported, with
that visibility retained on the new signed relationship. Private/encrypted
relationships remain excluded. V2 reaction categories resolve `thread` to
thread/idea/note and `post` to post/comment only when the target ID identifies
exactly one compatible record. Original signed target metadata is preserved.
Reactions with missing target metadata or non-public targets are reported and
left intact in the legacy store; the command never guesses their destination.

Validate the target profile, representative thread replies/reactions, the Home
feed of an incoming follower, and follow/unfollow through old and new target
DIDs. Original Ops and third-party publication signatures must remain unchanged.

## Local regression checks

Use a dedicated test database (these commands do not target production):

```bash
cd ansible_relay/phoenix
export MIX_ENV=test
export POSTGRES_USER=hcchien
export POSTGRES_DB=elix_account_mapping_test
mix ecto.create
mix ecto.migrate
mix test test/legacy_account_data_migration_test.exs \
  test/legacy_content_migration_test.exs test/v3_direct_content_test.exs \
  test/v3_read_plane_test.exs
```

Run the full Relay suite after the targeted checks pass.

`POSTGRES_USER=hcchien` is the existing local role on this workstation; use the
appropriate test role on other hosts. Verification on 2026-12-11 completed all
schema migrations, 42 targeted tests (including 21 mapping cases), and the full
592-test Relay suite successfully. These checks used synthetic identities in
the isolated database. See the dated production report for the separate rollout.
