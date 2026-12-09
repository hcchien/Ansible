# Following signature and stale public-profile diagnosis

## Constitution Review

The engineering constitution and compliance review were read in this task's conversation. This repair preserves verified local evidence through a view model; it does not label unknown content as verified, publish private data, or weaken independent authority/checkpoint requirements. Existing unrelated worktree changes are excluded. No production mutation or release was performed.

## Confirmed evidence

- Screenshot IMG_1965 shows the followed author's new Murmur without `signed`; IMG_1966 shows older content on the same author's public profile.
- Public Relay delta, bounded page after cursor 132, contains entity `289a8bb5-af36-401b-8d80-fe0e17e4a841`, op `95698d3b-8cdf-461a-9e14-ca69d76db67b`. Relay received it on 2026-09-12 at 15:05:20 UTC. The public operation contains a signature, public key and one-anchor identity chain.
- Running `AnsibleAppview.Ingest.AuthorVerifier.verify/2` locally against that exact operation returns `{:ok, ~U[2026-12-12 11:01:16.918388Z]}`. This establishes cryptographic signature/chain validity under that evidence; it does not establish acknowledgement by the production independent witness.
- The author's public AppView timeline returns 24 items, no continuation, with newest Murmur at 2026-09-05 17:04 UTC (September 6 Taiwan). The screenshot's newer Murmur is absent.
- Public AppView metrics report `appview_ingest_rejections_total{reason="authority_checkpoint_required"} 4` and drain consecutive failures 0. This reason is aggregate, not per-author proof.

## Confirmed App defect and local fix

`LocalDeltaFilterSource` constructs `ContentTimelineItem` without a verification argument. Its constructor defaulted to false even if `entry.item.signatureVerified` was true. HomeShell explicitly forwards this false value to the card, overriding the verified content record. AppView-sourced items explicitly carry true; locally authored cards use a separate path. This explains the source-dependent badge behavior.

The false default originated in commit `88c55409` (2026-07-21), before the September follow-list name changes. The fix defaults to the persisted content verification flag, while retaining explicit true/false overrides. It does not infer trust from being followed or from author identity.

Regression test failed with expected true / actual false before the fix. After the fix, 10 local/AppView feed-source tests passed and targeted Dart analysis reported no issues. Unverified content stays false and explicit false overrides stay false.

## AppView diagnosis still requiring confirmation

The independent authority witness introduced in `41f1c22` requires an acknowledged checkpoint before first indexing and persists pending operations. Missing checkpoint is consistent with the observed metrics, valid operation signature and missing public-profile post. Current evidence does not prove that this exact operation is one of those four rejections. Do not bypass the witness, seed authority from an untrusted firehose, or blindly rebuild projections.

GCP access was restored on September 13 after the user completed `gcloud auth login`. Read-only queries explicitly used company account `hcchien@reviz.tw` and project `elix-498805`; no production configuration was changed.

### GCP log findings (September 13)

- AppView revision `ansible-appview-prod-00013-h7d` is Ready and receives 100% of service traffic; its readiness transition was September 7 at 08:04 UTC.
- A September 6 onward query for the exact operation ID, `authority_checkpoint_required`, `AppView ingest`, or `AppView poll` returned no entries.
- The exact six-minute window September 12 15:04–15:10 UTC returned no AppView warning/error entries. Requests for the target thread returned HTTP 200; this establishes endpoint response, not presence of the post in its response body.
- Relay delta requests with limit 500 returned 200 at 15:05:49 UTC (cursor 159), 15:06:54 (cursor 160), and 15:07:56 (cursor 161). Cursor progress is consistent with continued ingestion, not proof of acceptance of the target operation.
- Recent error records include Postgrex TCP connection closures on September 8–9, `Uncaught signal: 10` records on September 11, and an ActivityPub inbound delta timeout on September 11 at 23:36 UTC (September 12 07:36 Taiwan). None of these records establishes the cause of the friend's missing September 12 post or earlier device upload failures.
- Source inspection explains the absence of a per-operation rejection log: `Folder.record_rejections/1` increments reason counters only; malformed/poison operations have a separate log. `Witness.observe/3` stores selected authority failures in `authority_pending` with DID, operation ID, log ID, digest, and reason.

### Confirmed production database cause (September 13)

A connection through the official Cloud SQL Proxy queried `ansible_appview_prod` with `default_transaction_read_only=on`, a 10-second statement timeout, and `BEGIN READ ONLY`/`ROLLBACK`. Credentials remained in process memory/environment and were not printed or written to a file. The queries were limited to the target DID/op and the Relay ingest cursor.

- `authority_pending` contains op `95698d3b-8cdf-461a-9e14-ca69d76db67b`, `log_id=160`, with reason `authority_checkpoint_required`.
- `authority_observations` has no row for this DID/op.
- `authority_frontiers` has no row for this author DID.
- Relay ingest cursor is 165, updated September 13 10:57:19 UTC.

This confirms that AppView received this operation but withheld projection because the author's independent authority checkpoint is missing. It is not a Relay delivery failure. A valid operation signature alone does not satisfy the witness checkpoint requirement.

### Deployment verification (September 13)

- Both production services deploy commit `41f1c223de3a134c2ce9bec7e3e8b84aa79a54f7`: AppView revision `ansible-appview-prod-00013-h7d` and Relay revision `ansible-relay-prod-00036-cjh`, each Ready with 100% traffic.
- Cloud Build runs `75db485a-37e2-4bc0-9757-b270d3c87d72` (AppView) and `134e5bb1-937e-4d04-bed4-470693fb4263` (Relay) succeeded September 7. Readiness transitions were 08:04 and 08:10 UTC respectively.
- Remote `prod` is `9d40426a8efe75e5f7c14d9d3ba01e7fcb08f9c3`. Its backend/identity-contract paths have no committed differences from `41f1c22`. The live prod triggers include only each backend subtree and shared identity-resolution contract paths, explaining why subsequent App changes did not rebuild these services.
- The local workspace contains unrelated uncommitted Relay work; it is not deployed by a Git push of other committed changes and was not included in this diagnosis.

No production database mutation, rebuild, or authority bypass was performed. Re-deploying unchanged backend code will not create this author's missing checkpoint. Author-device checkpoint establishment and explicit public-history revalidation remain the supported recovery path.

## Next device check

Record both devices' version/build and the author's manual-sync result. On the author's device, a current production build's explicit sync establishes its checkpoint. If previously received public history remains pending, the existing “重新驗證本機公開歷史” action can authorize only that author's locally retained sent/synced public or unlisted operations, then retry the exact pending records. Check success count and re-query the same entity in AppView. This cannot be performed on the reader's device for a friend's identity. Do not reset the identity or delete application data as a debugging step.

## Evidence files

Local diagnostic artifacts are in `/private/tmp/elix-1965-matched-op.json`, `/private/tmp/elix-1965-signature-check.log`, `/private/tmp/elix-signed-regression-before.log`, `/private/tmp/elix-signed-regression-after.log`, and `/private/tmp/elix-signed-analyze.log`. Only the matching public operation was retained; other Relay content was not saved.
