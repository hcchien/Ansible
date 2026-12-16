# Feed engagement actions

Render reply and reaction icons with real counts, without visible Reply text.
Keep accessible labels and a compact click target. Reuse the existing reaction
picker, including switch/remove, on home and discovery cards. V3 reactions must
also support notes, murmurs and comments, preserving exact target identity.

Read counts in one batched engagement query for the returned feed page, never
one browser request per card. Count current, public, readable, nonremoved rows;
deduplicate reactions by target and author. Return only aggregate counts and
the requested viewer's public reaction revision, not complete reactor lists.
The viewer hint affects presentation only and grants no write authorization.

## Constitution Review

Existing hosted-custody writes remain cookie authenticated, signed, subject to
ownership, current policy, locks and rate limits. Legacy signing is unchanged.
No qualifications, private content, credentials, identity proofs or keys are
added to reads. Counts exclude private/unlisted/protected or removed children.
No changes to feed order, ranking, nullifiers, external hosts or migrations.
Public reading remains anonymous; reactions require the existing capability.
This scoped change does not assert overall constitution compliance.
