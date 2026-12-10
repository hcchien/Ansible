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

## Release

Pushed `5b8cb1a46e0c3a2bfb577ee568b20ef3893edcc8` to `main` and `prod`.
Cloud Build succeeded for all four triggered jobs:

- Production Core: `bb12060a-64b6-4f6b-9118-290273660048`.
- Development Core: `df4d4fe3-cf97-45c9-9530-528b9d1b8bef`.
- Production frontend: `6c238707-d022-4efe-8371-6709435efb86`.
- Development frontend: `60044721-9cda-4b3f-8f2a-400ede0a80f9`.

## Follow-up: Web account entry and sign-out

The user also reported missing sign-out and verification entry points. The
header now exposes an account menu, and the mobile “You” tab opens account
settings. V3 settings show the current handle, effective qualification tier,
allowlisted attributes and a public-profile link, while retaining language,
theme and motion preferences. They describe hosted custody rather than the old
local identity/recovery placeholders.

Sign-out now calls the session lifecycle's server revocation endpoint, then
clears in-memory drafts and returns to public browsing. Failure leaves the
session available for retry; duplicate requests are suppressed. Account data,
qualifications and sessions on other devices are not deleted.

The verification entry explains Google/GitHub's currently unconfigured state,
and provides the actual phone-app NFC path using the same account. Refresh
reads the current server qualification rather than extending validity or
granting trust locally. This does not add a browser NFC flow, an account-only
QR handoff, or enable unconfigured OAuth. Lv.1 Chinese labels now correctly say
verified account, reserving human verification for Lv.2.

The same Constitution Review applies. No identity document data is entered on
this page; no qualification bypass or account migration is added.

Validation: all 41 frontend test files passed, including real-client request
coverage for cookie-backed logout, retries, duplicate suppression and refreshed
qualifications. At a 390-pixel viewport, the account menu, sign-out action,
mobile “You” tab and expandable phone verification instructions were inspected
in the browser. The preview used local fixture data only.

Web account changes were pushed as `b5c80c8d525690c7d8fa38b6bf63e0a17bbc934f`
to both branches. Frontend Cloud Builds succeeded in both environments:
production `f2de781e-3600-4b27-9ba0-65e8afd17b58` and development
`42255d0b-a546-420b-832f-24648807401b`. All six changed production UI assets
match the validated local source by SHA-256. No real user was logged out during
validation. Public production actor search returned V3 `hcchien` and `hcc129`
records, and the searched DID resolved to its matching V3 public profile.
