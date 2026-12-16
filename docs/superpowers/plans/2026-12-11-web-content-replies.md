# Web content replies

The mixed feed exposed standalone content pages that rendered replies without
a composer. V3 also rejected note/murmur reply roots because parent resolution
only looked for a discussion thread.

Add an explicit reply link on feed cards and reuse the existing reply composer
on content pages. Preserve the exact discussion root and board context. Extend
V3 parent resolution to notes and murmurs, fail closed for missing/deleted or
ambiguous parents, and retain existing board gates and thread locks. Verify
signed reply persistence, thread-feed reads, UI submission, and authorization
regressions before a limited Web/Relay production rollout.

## Constitution Review

- V3 hosted custody keeps authenticated cookie writes and server-signed public
  content; legacy signing is not silently switched to hosted custody.
- Only explicitly submitted public reply text and chosen mentions leave the
  client. No private content, identity proofs, credentials or keys are added.
- Existing current qualifications, board policy, locks, rate limits and
  ownership checks remain enforced by the server. No ranking/trust changes.
- No nullifiers, external hosts, schema migration or historical data rewrite.
- Anonymous reading remains available. Existing export limitations are unchanged;
  this repair does not claim broader constitution compliance.
