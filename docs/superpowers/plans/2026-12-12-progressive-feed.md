# Progressive public feed loading

Return content pages before engagement and ancillary metadata in Web and native
V3 clients. Keep follow selection, ordering, cursors, moderation, visibility and
all write authorization on the server. Support older clients with inline counts
by default; first-party clients opt into light reads. Fetch engagement in bounded
batches, never per card. Missing counts are unknown, not zero. Replies load only
on detail pages, one cursor page at a time. Late responses must be scoped to the
route/account/request and must not overwrite newer writes or active editors.

Backend: batch legacy source/history/key/current-account lookups, retain source,
parent, ownership, signature and current-authority checks. Aggregate native
engagement in PostgreSQL, returning only counts and the viewer selection. Add
concurrent partial indexes for JSON target/parent references. No persistent read cache or summary table is
introduced: deletions and policy changes must remain effective immediately.

## Constitution Review

Public reads remain anonymous and stateless. Only public entity references and a
public viewer presentation hint leave clients. No private data, identity proofs,
credentials or keys enter these requests. Hosted custody, qualifications, ranking
and signed publication acceptance are unchanged. Server visibility/moderation
checks continue before counts are exposed; imported records retain provenance and
current source validation. No new Op projector, nullifier, federation surface or
claim of completed export/compliance is introduced.

## Validation

Exercise deferred content before stalled stats/metadata, stats failures, late route
and account changes, cursor paging, reaction toggles after hydration, batch bounds,
privacy/moderation exclusions and legacy revocation/deletion checks. Compare light
and inline ordering and metadata; verify batch counts match the compatibility path.
