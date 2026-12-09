# Reaction Sync Behavior Test Plan

> Status: executable behavior-test specification
>
> Date: 2026-08-10
>
> Scope: public Forum thread/post reactions from Wallet/App, Relay operation
> ingestion and aggregation, replica sync, and AppView read projection.

## Problem Statement

The client must not treat a reaction as a device-local decoration.  A reaction
is a signed, public interaction whose state is replicated through the Relay so
that every eligible replica can render the same per-emoji totals and the
reacting user's own selected emoji.  The Relay is authoritative for accepting
immutable operations and deriving active-reaction state; it is **not** the
authority for a user's identity or signing key.

This plan specifies behavior, not an implementation.  Each test identifier is
stable and may be assigned independently.  A test initially failing because a
capability is absent is expected and must remain enabled (not skipped) until
the implementation lands.

## Constitution Review

Applies: yes — the feature writes signed identity-attributed operations to a
Relay and exposes public interaction data.

- **Identity autonomy:** Wallet signs the exact operation locally.  No Relay,
  AppView, or Forum Host may fabricate a reaction for a DID.
- **Data autonomy:** only reactions to public or unlisted, distributable
  thread/post content may enter this rail.  Private/restricted content fails
  closed; a reaction does not silently disclose its target, board membership,
  or user.
- **Minimal disclosure:** the payload contains only reaction routing/state
  fields and timestamps.  It contains no VC, personhood commitment/nullifier,
  raw identity, private key, access token, or private content.
- **Integrity and Sybil resistance:** Relay validates signatures and policy,
  records reason-coded rejection, and permits one active reaction per
  `(author DID, target type, target ID)`.  Trust/rate-limit policy must be
  enforced server-side, not inferred from the UI.
- **Community governance:** a hosted-board reaction obeys that board's
  reaction/moderation policy, and a removal is visible as absence from the
  active aggregate rather than an unexplained rewrite.

Known compliance gaps still apply: hardware custody and external-host policy
use are incomplete per
`docs/superpowers/specs/2026-05-24-engineering-constitution-compliance-review.md`.
These tests must not claim they close either gap.

## Contract Under Test

### Supported state and operation model

| Item | Required behavior |
| --- | --- |
| Targets | `thread` and `post` only; IDs are non-empty stable IDs. |
| Types | `thumbsUp`, `happy`, `sad`, `angry`. Unknown values reject. |
| Identity | One active reaction per author/target, with a stable reaction entity ID. |
| Create | Signed `reaction/insert` with `targetType`, `targetId`, `reactionType`, optional public `boardId`, and `createdAt`. |
| Change | Signed `reaction/update`, same entity and target; changes type without increasing active count. |
| Remove | Signed `reaction/delete`, same entity and target; removes from active state. |
| Idempotency | Same `opId` is accepted once; replay is reported as duplicate and does not change totals. |
| Aggregate | Counts are active reactions grouped by type, with `total` equal to their sum. |

### Required read model

The implementation must expose an authenticated-or-public-as-policy-permits
read model from the Relay/AppView for a target, or include equivalent aggregate
fields in its canonical thread/post response.  The read model must return:

```json
{
  "targetType": "post",
  "targetId": "post-1",
  "counts": {"thumbsUp": 2, "happy": 1, "sad": 0, "angry": 0},
  "total": 3,
  "viewerReaction": "happy"
}
```

`viewerReaction` is omitted/null when the viewer is anonymous or has no active
reaction.  The response must never disclose the list of reactor DIDs unless a
separate, explicitly specified public-attribution feature authorizes it.

## Shared Fixtures and Oracles

- Actors: `alice`, `bob`, `carol`, each with independently generated DID key
  pairs and a valid Relay identity-cache/anchor fixture.
- Targets: public `thread-1`, public `post-1` in `board-1`, and
  `private-thread-1` / restricted-board fixtures.
- Clock: fixed UTC time supplied by the test harness; operation IDs are
  deterministic except where uniqueness itself is under test.
- Signature oracle: canonical signature payload is exactly the current
  `author_did`, `entity_id`, `entity_type`, `op_id`, `op_type`, and encoded
  `payload` contract.  Altering any signed field invalidates it.
- Aggregate oracle: fold accepted operations in increasing Relay log order;
  only the last valid active state of each reaction entity contributes.  A
  failed/replayed/unauthorized operation contributes nothing.
- Eventual-consistency budget (E2E only): Relay acceptance ≤ 2 s; projection
  visible to a second client/AppView ≤ 10 s, with polling rather than sleeps.

## Test Matrix

### A. Wallet/App authoring and local-first behavior

| ID | Given / When / Then | Automation target |
| --- | --- | --- |
| RXN-A01 | Given Alice selects `thumbsUp` on a public post with no current reaction, when she confirms, then one local reaction is shown, one pending signed `reaction/insert` is enqueued, and its payload has the required target/type fields. | Dart widget + service |
| RXN-A02 | Given Alice has an active reaction, when she changes it from `thumbsUp` to `happy`, then the same entity ID is retained, local total is unchanged, and exactly one `reaction/update` is queued. | Dart widget + service |
| RXN-A03 | Given Alice has an active reaction, when she removes it, then it disappears locally, total decreases once (never below zero), and one `reaction/delete` with target metadata is queued. | Dart widget + service |
| RXN-A04 | Given a picker dismissal, when no selection is made, then no local state, queue entry, or network request changes. | Dart widget |
| RXN-A05 | Given a reaction tap is already in flight, when it is tapped again, then only one mutation is authored. | Dart widget |
| RXN-A06 | Given no local DID, signer, or permitted reaction capability, when the reaction control is rendered, then it is disabled/absent and creates no op. | Dart widget |
| RXN-A07 | Given offline Relay transport, when Alice creates/changes/removes a reaction, then optimistic local state persists and the signed op remains retryable; it is not discarded or falsely marked synced. | Dart service integration |
| RXN-A08 | Given the network returns, when the pending queue flushes, then each reaction op is delivered once and marked synced only after Relay acceptance (or duplicate acknowledgment). | Dart service integration |
| RXN-A09 | Given private/restricted target content, when a reaction is attempted, then the client fails closed before enqueue/HTTP and exposes a reason-coded user-facing failure. | Dart service + widget |
| RXN-A10 | Given an op is created for each lifecycle action, when decoded, then it has no credential, nullifier, raw identity, private content, auth token, or key material. | Dart unit |

### B. Relay acceptance, authorization, and operation log

| ID | Given / When / Then | Automation target |
| --- | --- | --- |
| RXN-B01 | Given Alice's valid signed insert, when posted to `/api/v1/ops`, then Relay returns accepted status/log ID and the delta contains the original immutable op and author DID. | Elixir controller + integration |
| RXN-B02 | Given a valid insert, when any signed field or signature is altered, then Relay rejects it; no op-log row or aggregate state is created. | Elixir controller |
| RXN-B03 | Given malformed base64/JSON, blank target ID, unsupported target type, unknown reaction type, or missing required field, when ingested, then Relay returns a reason-coded 4xx and changes no state. | Elixir parameterized |
| RXN-B04 | Given Alice's active reaction, when Alice inserts another entity for the same target (including a concurrent-device race), then exactly one request wins, the other gets `active_reaction_exists`, and count remains one. | Elixir concurrent integration |
| RXN-B05 | Given Alice's reaction, when Bob updates or deletes it, then Relay returns `not_original_author`; the original active state and counts remain intact. | Elixir controller |
| RXN-B06 | Given Alice's reaction, when Alice updates it with the same entity/target, then Relay accepts it and the state changes type without adding another active reaction. | Elixir controller + aggregate |
| RXN-B07 | Given Alice's reaction, when an update changes `targetType` or `targetId`, then Relay rejects it as an invalid mutation; no target can be moved. | Elixir controller |
| RXN-B08 | Given Alice's reaction, when Alice deletes it, then Relay accepts one delete; the active state is removed and a new insert may subsequently be accepted. | Elixir controller + aggregate |
| RXN-B09 | Given an accepted operation, when the identical `opId` is replayed, then Relay returns duplicate semantics and neither log nor counts change. | Elixir controller |
| RXN-B10 | Given board reaction policy/rate limit/moderation denial, when a valid op is submitted, then Relay rejects it reason-coded, records only permitted audit metadata, and exposes no forbidden target data. | Elixir policy integration |
| RXN-B11 | Given private/restricted targets, when a raw reaction op is submitted directly, then Relay fails closed and does not publish it in the global/board delta. | Elixir controller + delta |
| RXN-B12 | Given accepted create/update/delete operations, when delta is paginated or resumed from a cursor, then each is returned exactly once in log order and no reaction op is skipped across a transaction gap. | Elixir OpStore integration |

### C. Relay aggregate/read-model behavior

| ID | Given / When / Then | Automation target |
| --- | --- | --- |
| RXN-C01 | Given Alice=thumbsUp, Bob=thumbsUp, Carol=happy on one target, when aggregate is read, then counts are `2/1/0/0` and total is 3. | Elixir aggregate integration |
| RXN-C02 | Given one user changes type, when aggregate is read, then the old bucket decrements, new bucket increments, and total is unchanged. | Elixir aggregate integration |
| RXN-C03 | Given one user removes their reaction, when aggregate is read, then exactly that bucket and total decrement; repeated/replayed delete cannot decrement again. | Elixir aggregate integration |
| RXN-C04 | Given a viewer with `happy`, another viewer with none, and an anonymous reader, when each reads the same target, then global counts match while `viewerReaction` is respectively `happy`, null, and omitted/null. | Elixir endpoint integration |
| RXN-C05 | Given reactions on a thread and a post with colliding IDs, when each is read, then aggregates remain isolated by `(targetType, targetId)`. | Elixir integration |
| RXN-C06 | Given unknown/missing aggregate target, when read, then return an empty zero aggregate or documented 404 consistently, never another target's data. | Elixir endpoint |
| RXN-C07 | Given repeated reads, when no accepted operation intervenes, then responses are deterministic and never expose reactor DID lists or sensitive payload fields. | Elixir endpoint |
| RXN-C08 | Given restart/rebuild/snapshot plus subsequent delta, when aggregate is recomputed, then it equals the pre-restart aggregate exactly. | Elixir persistence integration |

### D. Remote client sync and local projection

| ID | Given / When / Then | Automation target |
| --- | --- | --- |
| RXN-D01 | Given Bob's accepted remote insert on an enabled public board, when Alice syncs from cursor 0, then her local repository gains Bob's reaction and UI total updates. | Dart service integration |
| RXN-D02 | Given remote update then delete, when Alice syncs them in successive pages, then the local reaction changes type then disappears, and totals follow. | Dart service integration |
| RXN-D03 | Given overlapping/replayed delta pages, when Alice syncs them, then local reaction identity and aggregate remain idempotent. | Dart service integration |
| RXN-D04 | Given a reaction whose payload's board/target does not match the enabled board or known parent target, when synced, then it is ignored and the cursor behavior is documented/tested (no injection into another board). | Dart service integration |
| RXN-D05 | Given invalid/missing signature, unknown author, malformed payload, or unknown reaction type in remote delta, when synced, then it is not projected and a reason-coded diagnostic is recorded. | Dart service integration |
| RXN-D06 | Given a reaction arrives before its target, when the target later arrives or next sync runs, then the reaction is eventually projected exactly once; no permanent loss or phantom count. | Dart service integration |
| RXN-D07 | Given Alice's own local pending op is later seen in Relay delta, when sync runs before/after dispatch acknowledgment, then it reconciles to one reaction rather than duplicating the count. | Dart end-to-end service |
| RXN-D08 | Given a disabled board subscription or private board, when a reaction delta arrives, then it is not locally projected through public sync. | Dart service integration |

### E. AppView and cross-device end-to-end behavior

| ID | Given / When / Then | Automation target |
| --- | --- | --- |
| RXN-E01 | Given Alice reacts on device A and Relay accepts it, when device B polls Relay/AppView, then B shows Alice's reaction in the target aggregate within the consistency budget. | black-box E2E |
| RXN-E02 | Given Alice changes/removes the reaction on A, when B refreshes, then B changes/removes the same entity and has no stale extra count. | black-box E2E |
| RXN-E03 | Given three concurrent users react with mixed emoji, when both device B and AppView read the target, then their counts equal Relay's aggregate oracle. | black-box E2E |
| RXN-E04 | Given AppView replays Relay history from zero, snapshots, or a restarted cursor, when it serves a thread/post, then reaction aggregate matches Relay and excludes rejected/private ops. | Elixir AppView integration |
| RXN-E05 | Given AppView consumes an invalidly signed or policy-rejected reaction, when a target is read, then it does not affect aggregate and the ingest failure is reason-coded. | Elixir AppView integration |
| RXN-E06 | Given Relay/AppView is temporarily unavailable, when a user reacts locally, then UI labels the state as pending/retryable rather than presenting it as globally counted; it converges after recovery. | Flutter + E2E |

## Assignment Packs

Each pack has exclusive file ownership unless its assignee explicitly coordinates
with the integrator.  Agents should add tests before implementation changes and
report: executed command, pass/fail count, new failures, and blocked cases.

| Pack | Cases | Suggested ownership | Primary command |
| --- | --- | --- | --- |
| P1 Client authoring | A01–A10 | `ansible_node/app/test/` plus core builder tests | `flutter test test/...` |
| P2 Relay ingest | B01–B12 | `ansible_relay/phoenix/test/ops_controller_test.exs` / OpStore tests | `mix test test/ops_controller_test.exs` |
| P3 Aggregate API | C01–C08 | new Relay aggregate endpoint/projector tests | focused `mix test` |
| P4 Replica sync | D01–D08 | `ansible_node/app/test/remote_sync_service_test.dart` | `flutter test test/remote_sync_service_test.dart` |
| P5 AppView/E2E | E01–E06 | `ansible_appview/phoenix/test/` and integration harness | service tests + E2E command |

## Definition of Done

- All RXN cases are implemented, enabled, and passing in their owning suite.
- At least E01–E03 run against real Relay persistence and two distinct client
  identities; mock-only success is insufficient.
- The aggregate endpoint/projection returns only counts and the requesting
  viewer's own reaction, never a reactor identity list by accident.
- Private/restricted target tests (A09, B11, D08, E04) pass before release.
- Dashboards/logs provide reason-coded counts for rejected ops and projection
  failures without recording sensitive payload data.
- The full test run and any environment-only exclusions are recorded in the PR;
  no RXN test is skipped as a substitute for an unsupported feature.

