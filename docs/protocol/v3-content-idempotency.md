# POST /api/v3/content Idempotency-Key

Status: implemented locally on branch `backend/content-idempotency` (not deployed).
Sources: Flutter `v3_drafts_idempotency_api_proposal_v0.2.md` §3 and Backend review v0.2 §1.4.

## Scope

Only `POST /api/v3/content` accepts `Idempotency-Key`. The header is optional:
a request without it behaves exactly as before and stores no idempotency record.
`POST /api/v3/ops`, `PATCH /api/v3/content/:type/:id` and
`DELETE /api/v3/content/:type/:id` reject a request that carries
`Idempotency-Key`, `draft_id` or `draft_revision` with
`422 {"error":"idempotency_not_supported"}`.


## Replies and comments

Web and Flutter V3 publish board replies through `POST /api/v3/content` with
`entity_type: "post"`, `payload.threadId` and, for a nested reply,
`payload.parentPostId`. The same endpoint also accepts `entity_type: "comment"`.
These replies use the same table, fingerprint, replay, concurrency, push,
rate-limit and deletion rules as top-level posts. Changing `threadId`,
`parentPostId` or `entity_type` while reusing a key returns
`422 idempotency_key_reused`.

Other reply paths keep their existing protocol-specific deduplication and do
not write `content_idempotency_keys`:

| Client path | Endpoint | Existing deduplication |
|---|---|---|
| Legacy Web passkey `forum.reply` | `POST /api/v1/web-publication/operations` | Signed `operation_id` and `operation_hash`; lookup at `GET /api/v1/web-publication/operations/:operation_id` |
| Legacy Flutter signed comments and replies | `POST /api/v1/ops` | Signed `op_id`; duplicate operations are rejected and the client treats duplicates as synced |
| Flutter distribution of published content | `POST /api/v1/publication-intents` | Signed `intent_id` |
| Web and Flutter deliberation replies (outside S2) | Deliberation API `POST .../replies` | `intent_id` and a digest of method, path and body |

`POST /api/v1/forum-host/web/threads` creates top-level threads only.
S2 clients should use V3 `POST /api/v3/content` when they need `Idempotency-Key`
and the submission lookup below.

## Key format

* 1 to 255 characters, visible ASCII only (`0x21`–`0x7E`: no spaces, no control
  characters, no non-ASCII). UUID v4, which Web and Flutter send, is valid.
* Keys are case-sensitive and stored as sent.
* An empty key, a longer key, a disallowed character, or more than one
  `Idempotency-Key` header returns `422 {"error":"invalid_idempotency_key"}`.
* The key is scoped to `(account_id, idempotency_key)`. Different accounts can
  use the same key independently.

## Order of checks

1. Session and `forum:post` scope (Bearer or `elix_session` cookie). Failure: 401 / 403.
2. Cookie-authenticated requests that send an `Origin` header: the origin must be
   in the web allowlist, otherwise `403 invalid_origin`.
3. `expected_author_did` is required: missing → `422 expected_author_did_required`;
   different from the session account → `409 account_changed`.
4. Key format.
5. Idempotency lookup inside the `HostedContentStore.write/3` transaction.

A replay therefore never returns a stored receipt to a logged-out, revoked or
switched account.

## Fingerprint

SHA-256 of canonical JSON (sorted keys) of `method` (`POST`), `path`
(`/api/v3/content`), `entity_type`, `entity_id` as sent by the client
(`null` when omitted, computed before the server generates `e_<uuid>`),
the payload after string decoding and `boardId/board_id`,
`threadId/thread_id`, `targetDid/target_did` alias normalisation, without the
top-level `createdAt`, plus `draft_id` (lower-cased) and `draft_revision`.
Array order is significant.

## Results

| Case | Response |
|---|---|
| New key, publication succeeds | Normal `201` receipt; key, fingerprint, status and exact response body stored in the same transaction |
| Same key, same fingerprint, completed | Original status and byte-identical body, plus `Idempotency-Replayed: true` |
| Same key, different fingerprint | `422 {"error":"idempotency_key_reused"}` |
| Same key, first request still running | `409 {"error":"idempotency_in_progress"}`, `Retry-After: 1` |
| First request failed (4xx) | Nothing stored (transaction rollback); retry with the same key |
| Same key, content deleted since | `409 {"error":"content_deleted"}` |
| Key older than 72 hours | Treated as absent, even if not yet cleaned up |

A replay does not publish again, does not call
`Push.WakeScheduler.publication_accepted/2`, does not increment
`elix_hosted_content_writes_total`, and does not consume the content rate-limit
quota (`HostedContentPolicy` → `AbuseDetector.check_content/2`), because the
stored result is returned before authorization and rate limiting run.

## Concurrency and locking

Lock order inside the write transaction: `legacy_account_mappings` table lock
(follow only) → `hosted_accounts` `FOR SHARE` → idempotency
`pg_try_advisory_xact_lock("content-idempotency:<account_id>:<key>")` →
idempotency row `FOR UPDATE` → entity advisory lock → content row.
A concurrent request with the same key that cannot take the advisory lock gets
409 instead of waiting. The lock is released when the transaction ends, so a
crash leaves no placeholder.

## Retention and deletion

* Records expire 72 hours after creation.
* `AnsibleRelay.ContentIdempotencyCleanupWorker` deletes expired rows hourly in
  `FOR UPDATE SKIP LOCKED` batches of 1,000. Interval:
  `:content_idempotency_cleanup_interval_ms` (default 3,600,000).
* Database triggers clear `response_status` and `response_body` (the receipt
  contains the full `signed_document`) and set `purged_at` in the same
  transaction as the removal. The key stays, so a retry cannot republish
  removed content. This covers:
  * every update that marks `hosted_contents.deleted = true`, including
    `DELETE /api/v3/content/:type/:id` and the `/api/v3/ops` adapter;
  * every hard `DELETE` of a `hosted_contents` row, including direct SQL
    admin or demo cleanup;
  * `remove_post_from_board`, recorded by both board moderation and
    `/api/v3/safety/decisions`, which hides the post without changing
    `hosted_contents.deleted`;
  * `hide_context_note`, for context notes.
* For follows, only the unfollowing author's receipts are purged.
* Locking or unlocking a thread and dismissing a report do not purge receipts.
* Deleting a `hosted_accounts` row cascades to that account's records. The
  ActivityPub account-deletion ceremony only hides the federated actor and
  removes follower edges; it does not delete hosted content or the hosted
  account.
* `TRUNCATE hosted_contents` does not fire row triggers. The Relay has no
  runtime path that truncates this table.

## Submission lookup

```http
GET /api/v3/content/submissions/6f1c2a9e-3b7d-4c55-9a0e-2d8f4b1c7e10?expected_author_did=did%3Aelix%3A...
Authorization: Bearer <session>
```

Web clients send the `elix_session` cookie instead (`credentials: "include"`).
Encode the path key with `encodeURIComponent`. For any valid key, including `/`,
`.` and `..`, the equivalent header form can be used:

```http
GET /api/v3/content/submissions
Authorization: Bearer <session>
Idempotency-Key: 6f1c2a9e-3b7d-4c55-9a0e-2d8f4b1c7e10
```

The lookup always uses `(session account_id, key)`. Another account's key and an
unknown key produce the same 404. Authentication and cookie Origin checks are
the same as for keyed writes (`forum:post` required). The
`expected_author_did` query parameter is optional but recommended; if present
and different from the session account, the response is `409 account_changed`.
All responses send `Cache-Control: private, no-store`.

| Response | Meaning |
|---|---|
| `200 {"status":"completed","http_status":201,"entity_type":"post","entity_id":"e_…"}` | Published. The response also contains every other field of the original receipt. |
| `200 {"status":"in_progress"}` | The caller's publication with this key is still running. `Retry-After: 1`. |
| `200 {"status":"deleted"}` | Published and later deleted or removed. No receipt is returned. |
| `404 {"status":"not_found"}` | No successful submission for this caller and key, or the record expired (72 hours). |

Lookups are read-only. They have a separate local per-account limit: burst 30,
refilling one request per second. Exceeding it returns `429 rate_limited` with
`Retry-After: 1`. Lookups do not consume content publishing quota.

## Client recovery after a network drop

Generate one key per composition and keep it with the draft until the result is
known. Do not resend automatically just because the device came back online;
start recovery when the user retries.

1. GET the submission with the original key and `expected_author_did`.
2. `completed`: treat the receipt as success, clear the draft and show the post
   or reply. Do not POST again.
3. `in_progress`: wait for `Retry-After`, then repeat the GET.
4. `404 {"status":"not_found"}`: retry the original `POST /api/v3/content`
   with the **same** `Idempotency-Key` and the same content.
5. `deleted`: stop and keep the local draft until the user decides. Do not republish.
6. The GET itself fails (network error, 429, 5xx), or any other 404 occurs:
   keep the draft and the key. Retry the GET later; do not assume the content
   was not published.
7. `401` or `409 account_changed`: keep the draft for the original account and
   do not publish under another account.

If the retry POST returns `409 idempotency_in_progress`, go back to the GET.
If it returns `422 idempotency_key_reused`, the content differs from the
original submission; do not silently create a new key.

Records are retained for 72 hours. A `not_found` result for a draft older than
72 hours does not prove that it was never published; preserve or check the
client-generated `entity_id`, or ask the user before publishing that draft again.

## CORS

`put_cors_headers/2` adds `access-control-expose-headers: idempotency-replayed, retry-after`
and allows the `idempotency-key` request header for allowlisted origins.

## Migration

`priv/repo/migrations/20270101010000_create_content_idempotency_keys.exs`
creates `content_idempotency_keys` and its purge triggers. Rollback also removes
those triggers. **Run it before deploying the Relay build
that uses it.** Rollback drops the table; published content is not affected.

## Example

```http
POST /api/v3/content
Authorization: Bearer <session>
Idempotency-Key: 6f1c2a9e-3b7d-4c55-9a0e-2d8f4b1c7e10
Content-Type: application/json

{"entity_type":"note","expected_author_did":"did:elix:…","payload":{"title":"t","content":"hello","visibility":"public"}}
```

First response: `201` with the receipt. Retry with the same key and body:
`201`, same body, `Idempotency-Replayed: true`.
