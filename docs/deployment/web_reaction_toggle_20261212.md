# Reaction toggle — 2026-12-12

Status: deployed; `ansible-web-prod-00100-cam` serves 100% of production traffic.
Candidate tag and temporary deployment credentials removed.

All Web reaction pickers now expose only four choices. Clicking the selected
choice cancels it; choosing another updates the existing reaction with its
current revision, preserving one reaction per author/target. The selected emoji
is colored with an accent background/border; unselected choices are grayscale.
The options float below the trigger without moving adjacent reply controls.

## Constitution Review

Presentation and gesture changes only. Existing authenticated, signed
create/update/delete APIs, ownership, current-revision checks, qualification
and board policy remain unchanged. No new storage, identity, moderation,
ranking, or migration behavior is introduced.

## Validation

All 48 Web test files pass. UI handler tests use the actual rendered selection
state to verify select, switch, cancel and reselect, including existing ID and
revision preservation. Local Chrome verified 2 → 3 → 3 → 2, exactly four
options, one highlighted choice after switching and none after canceling.
Screenshot confirms the colored selected option and floating menu.
No production content is changed during verification.

Three-file overlay: `forum_ui_app.mjs`, `forum_page_renderers.mjs`, `styles.css`.
Release recipe: `scripts/release/reaction-toggle-20261212/`.
Rollback revision: `ansible-web-prod-00097-but`.
Base image: `sha256:efde4d20cc6d485bf2b33bda1d96a2f61ee5374abac537ee10d39a39c94b8f18`.

Build: `62d95072-041a-4265-aa64-9485babad8c4` (SUCCESS).
Image: `sha256:15cb750053e0e7afc9b5562a61e0c220defd2c5bdaa625d74705467d7d71d151`.
New revision: `ansible-web-prod-00100-cam`.
All three candidate-served files exactly match the staged source. Production
Chrome with the existing signed-in account confirms a floating menu containing
only Like, Happy, Sad and Angry; no remove action and no console errors.
