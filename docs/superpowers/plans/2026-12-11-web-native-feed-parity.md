# Web/native feed parity and initial load

Use the native V3 read contract on Web: authenticated home uses `/api/v1/home`
with the current session DID, anonymous home and unqueried discovery use
`/api/v1/explore`. Preserve raw item order, 50-item pages and server cursors.
Expose chronological/verification-first and trust-tier-2 filters on both pages.
Do not change content visibility, server ranking, identity mappings or App code.

Read host/board metadata concurrently with the feed; eliminate per-board and
per-author request fanout from home. Notification badge reads run after the page
is available, with stale-route/account responses discarded. The dedicated
notification page continues to await its own data.

## Constitution Review

Public visibility, moderation and signature eligibility remain server-enforced.
No extra private/local content is uploaded. Account identity comes from the
restored session, never a configurable homepage reader. Ranking remains explicit
and user selectable; original signed content and canonical IDs remain unchanged.
No offline store, credential, federation or moderation authority is introduced.

## Verification

Check endpoint/query parity, server ordering/cursors, escaping, nonblocking
notification requests and stale response cancellation. Run the full Web suite,
compare live API IDs/order for home and explore, and verify the candidate and
production UI in the browser before considering rollout complete.
