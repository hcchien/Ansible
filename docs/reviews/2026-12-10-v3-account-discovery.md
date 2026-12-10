# V3 account discovery

Discover and mention pickers called `/api/v1/search/actors`, which still read
legacy profile Ops through `relay_read_items`. The public profile and follow
suggestion routes used that same source, while unified search already read
`hosted_accounts`. A new V3 account without a legacy profile was therefore
missing, and obsolete test identities could appear instead.

`HostedPublicActors` now supplies actor search, follow suggestions, public
profiles and the actor portion of unified search from `hosted_accounts`.
Registration alone makes an account discoverable. DID and handle always come
from that account; an optional public, signed, nondeleted V3 profile supplies
display name, bio and avatar. Search matches handle or public display name.
Pagination uses the unique handle, and suggestions exclude the reader before
applying the limit. Existing response envelopes and profile URLs are preserved.

## Constitution Review

Read the current constitution and compliance review. This repair follows the
V3 direct-read model without an Op projection, account migration, legacy DID
aliasing or custody changes. Old records remain stored but are not V3 discovery
results. Queries do not fetch login hashes or private keys. An explicit response
allowlist excludes grant internals, credentials and arbitrary payload fields;
current grant validity determines public trust badges. Only public signed profile
metadata is used; private/unlisted/deleted/unsigned data is excluded. This is a
focused correction and does not claim full repository compliance.

## Validation

- 7 new route-level regression tests cover new accounts without profile Ops,
  exclusion of legacy-only identities, V3 public metadata and canonical handles,
  private/unlisted/deleted/unsigned/mismatched-owner profiles, expired/revoked
  qualifications, pagination/reader exclusion, and literal wildcard escaping.
- Related Core suites: 22 passed. Complete Core suite: 556 passed. After reducing
  the account column selection, all 7 new regression tests passed again.
- Complete frontend suite: all 40 test files passed.
- No database schema or data migration is required.

Deployment must retain the existing reCAPTCHA implementation and App Attest
configuration. Previously deployed web/authentication workspace changes are
preserved in a separate prerequisite commit to prevent an older Git baseline
from reverting them during the next Cloud Build rollout.
