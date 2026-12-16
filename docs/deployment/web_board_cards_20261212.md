# Board cards — 2026-12-12

Status: deployed; `ansible-web-prod-00097-but` serves 100% production traffic.
Candidate tag and temporary deployment credential copy removed.

Board discussion cards share the home timeline surface, header/body layout,
spacing, and compact reaction/reply action renderer. Remove the old avatar,
status row, repeated board name, and side-mounted reaction controls. Preserve
thread routes, poll labels, reason-coded locks, and report controls.

Carry current public reply/reaction aggregates and the viewer's current reaction
through the board projection, so partial pages do not replace server totals.
Legacy responses without aggregates retain their existing projected counts.

## Constitution Review

This change presents existing public content and existing signed write actions.
It does not change authorization, qualification, custody, ranking, federation,
moderation decisions, or storage. The viewer hint only selects public reaction
state for display. Lock reasons and the report entry remain visible. No new
identity data or private content is collected; no migration is required.

## Validation

All 48 Web test files passed; targeted coverage checks board totals, the current
reaction revision, thread routes, and the shared icon row. Existing moderation
tests retain locked reasons and reporting behavior. Local Chrome confirms
24 px padding, 16 px corners, 20 px icons and counts; selecting a fixture reaction
changes 2 to 3 while replies remain 7. No production content was submitted.

Release recipe: `scripts/release/board-cards-20261212/`.
Baseline / rollback: `ansible-web-prod-00094-yat`, image
`sha256:ce443adc7c4236616c36c8fac08ba7bdd9db1875ea557fe1deb5884e5246f23c`.
Deploy only four frontend files over that image. Relay is unchanged.

Build: `c4884475-6ce3-4469-97fb-8f6446891b47` (SUCCESS).
Image: `sha256:efde4d20cc6d485bf2b33bda1d96a2f61ee5374abac537ee10d39a39c94b8f18`.
Candidate revision: `ansible-web-prod-00097-but`.
Candidate Chrome check on board 298: all three cards use 24 px padding,
16 px corners and 20 px icons. Reply counts 1, 1, 3 match the production
read API. Guest browsing works without signing in; no console errors.

Production browser verification: existing signed-in session on
`https://elix.cool/#/boards/298` renders all three cards with matching counts,
20 px icons, reaction pickers and retained report controls; no console errors.
