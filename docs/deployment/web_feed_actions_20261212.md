# Feed reply and reaction actions — 2026-12-12

Status: deployed. Both new revisions below serve 100% of production traffic.
Candidate tags and the temporary deployment credential copy were removed.

The home and discovery cards now show a reaction icon and count, then a reply
icon and count. No visible Reply label is rendered. Icons are 20 × 20 px with
40 px tall controls. Logged-in users can select, switch, and remove reactions;
their selected emoji is shown. Guests retain a login link for reactions.

Counts come from current public, verified, undeleted content, after moderation
and board visibility checks. Reactions are deduplicated by author and target.
The optional viewer hint selects an already-public reaction for presentation;
it grants no write authority. Existing signed publication, ownership, revision,
and posting checks remain in force. No schema or data migration is required.

Validation:

- All 48 Web test files and all 604 backend tests passed.
- Local Chrome exercised the actual UI handlers with an in-memory fixture:
  reaction count 2 → 3 → 3 → 2 for select, switch, remove; reply count remained 7.
- Browser measured both icons at 20 × 20 px and controls at 40 px tall;
  the action row contains only icons and numeric text.
- Candidate Relay health/readiness returned 200; unauthenticated content write
  returned 401. The first 50 explore items and their order exactly matched
  the previous production response after excluding the four new count fields.
- Candidate Web's four served files exactly matched the staged source.
  Chrome rendered 50 production-data cards with real reply counts, correct
  icon sizes, and no console errors. No production content was submitted.
- Production `https://elix.cool` was checked in the user's existing signed-in
  Chrome session: home has icon-only count rows and opens the four reaction
  choices; discovery shows 50 cards with real counts, 20 px icons, and 40 px
  controls. No real reactions or replies were published during validation.

Build: `9944d04b-8d52-41fc-9dbf-8f088a82aa8f` (SUCCESS).
Allowlisted overlay recipe and SHA-256 manifest:
`scripts/release/feed-actions-20261212/`.

| Service | New revision | Rollback revision |
| --- | --- | --- |
| Web | `ansible-web-prod-00094-yat` | `ansible-web-prod-00091-fug` |
| Relay | `ansible-relay-prod-00098-rum` | `ansible-relay-prod-00095-pef` |

Web image: `sha256:ce443adc7c4236616c36c8fac08ba7bdd9db1875ea557fe1deb5884e5246f23c`.
Relay image: `sha256:488fd290a0ed1bf8a5018c980dfe6d81a3967a00e0bd67b2d72d975944077525`.
Both are in `asia-east1-docker.pkg.dev/elix-498805/ansible`.

Rollout order: Relay first, then Web. Rollback order: Web first, then Relay,
using Cloud Run traffic updates to the revisions above in project
`elix-498805`, region `asia-east1`.
