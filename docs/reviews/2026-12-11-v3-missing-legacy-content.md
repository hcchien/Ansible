# V3 missing legacy content diagnosis

Date: 2026-12-11 (Asia/Taipei)

## Observed production behavior

- `GET https://relay.elix.cool/api/v1/explore?limit=5`: HTTP 200,
  `items: []`, `has_more: false`.
- `GET /api/v1/forum-host/boards`: HTTP 200, three existing boards:
  `2026` / 298, `board` / 369, and `101` / 1379.
- The signed-in Web page for board 1379 also shows zero threads.
- A complete public legacy delta scan (`cursor=0&limit=500`) returned 281
  visible operation records, ending at cursor 297 with `has_more: false`.
  Folding by entity type and ID and excluding latest delete operations yielded
  6 threads, 45 murmurs (Ideas), 9 notes, 11 posts and 74 comments. These are
  diagnostic candidates, not a verified count of currently publishable items.
- `GET /api/v1/content/thread/9ca18ffb-358a-484b-aaaf-624d8bc651b1`
  returned HTTP 200 with a legacy content item, original signature and authority
  evidence. At least this old thread remains readable through the legacy path.
  No post bodies, credentials or private data are retained in this report.

## Cause

The V3 unified feed in `AnsibleRelay.ReadModel.Queries` reads only
`hosted_contents`. Migration `20261209000007` adopted only operations whose
authors occur in `hosted_accounts`. Earlier self-custody publications were
excluded. The legacy direct-content route still reads `relay_read_items`
through `PublicReads`, explaining why it can return a thread absent from V3.

Legacy board references include composite local IDs such as
`1785979771777_1379`. `PostingGate.get_board/1` already resolves these aliases,
but V3 feed membership compares only the requested ID, hosted ID and numeric
board ID. Any adoption must canonicalize board references separately from the
unchanged signed payload.

## Required correction and Constitution Review

Prepare a bounded, idempotent adoption of already published legacy content,
or an explicitly isolated legacy read compatibility path. Preserve original
authors, signatures, timestamps, entity IDs, latest revisions, deletion and
moderation outcomes. Do not re-sign old publications as hosted content or claim
that self-custody accounts became hosted accounts. Do not reassign old content
to a recreated account merely because its handle matches.

Determine eligibility using current authority and public-board/read-policy
checks. Preserve original visibility; private, followers-only or local-only
content must not be made public. Handle thread/reply relationships and board
aliases, and keep unlisted content out of public discovery. The diagnostic
candidate counts above are not sufficient authorization or evidence to import
every candidate blindly.

Back up and dry-run before production adoption. Verify counts and representative
content across Web/App feed, board feeds and direct links. Add regression cases
for legacy self-custody authors, composite board IDs, deletion, moderation,
protected content and reruns. Do not weaken signature verification or author
ownership checks to make rows appear.

No migration, production write, account merge or local-data upload was performed
during this diagnosis. GCP CLI inspection was blocked by local credential-store
write permissions; database-level eligibility and counts remain unverified.
