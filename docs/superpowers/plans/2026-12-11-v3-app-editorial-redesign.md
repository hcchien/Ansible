# Elix V3 App: original visual language, progressive participation

## Constitution Review

Keep hosted custody and V3 direct public reads/writes. Reuse presentation from
AnsibleDesign, not legacy Drift/sync/identity plumbing. Public browsing requires
no authentication. Trust gates remain enforced by Core; account verification
is not personhood. Private legacy data is never uploaded. Drafts remain in the
composer's memory, explicitly disclosed; cancel/back confirms discarding changes.
No OAuth grant, permission, backend policy or automatic publication changes.

## Scope

- Restore complete paper/ink themes, typography, green accents, quiet separators,
  custom navigation and readable content cards. Support light/dark and text scale.
- Four destinations: Feed, Boards, Explore, Me; central compose is an action.
  Only implemented data sources get entrances. No placeholder notifications.
- Explore supports real search, board cards open their actual public feeds,
  Me shows the account's public timeline with settings/verification secondary.
- Composer is editable before login, keeps text through login/verification,
  supports Idea/Note/board discussion and explicit review/publication. A board
  context preselects its destination. Verification never auto-publishes.
- Retain qualification, App Attest, Passkey and OAuth callback regressions.
- Verify narrow layouts, dark mode, long content, paging and account changes.
  No production deployment or TestFlight upload as part of this UI rewrite.

## Implementation and validation

- Implemented shared editorial widgets and full light/dark themes, custom bottom
  navigation, board feeds, search, public author timelines and readable details.
- Implemented full-screen Idea/Note/discussion drafting with staged login,
  verification, review and explicit publication. Account changes reject publishing
  an existing account's draft; populated drafts require discard confirmation.
- Fixed search parsing for the API's `posts` envelope and added pagination
  deduplication, repeated-cursor protection and stale-response protection.
- Targeted regression suite: 51 tests passed across seven test files. Static
  analysis of six changed files passed without issues; `git diff --check` passed.
- Nine editorial tests also passed during preview capture. Covered 390 x 844
  light/dark layouts, 1.5 text scale with a 300-pixel keyboard, draft continuity,
  explicit publication, account changes, search and pagination.
- Preview fixtures are in `deliverables/app-redesign/`: feed-light.png,
  feed-dark.png, composer-light.png, composer-dark.png and my-content.png.
  These use test content, not production account data.
- Drafts remain in screen memory and do not survive app termination. Native
  device validation, packaging and TestFlight upload were not performed in this
  UI rewrite. No production services or OAuth settings were changed.


## Verification badge refinement

### Constitution Review

Presentation-only change following the user's direction to remove person labels.
Keep Lv.1 anti-abuse account verification distinct from Lv.2 document assurance:
outlined versus filled badges, accessible descriptions and tap explanations.
No identity, custody, data transfer, nullifier, access, moderation or ranking
policy changes. Public browsing remains available. No external hosts added.

### UI decisions

- Name-adjacent icons replace repeated tier text on posts. Lv.1 uses a neutral
  outlined check; Lv.2 uses a blue filled check. Details clarify what was verified
  and do not imply a content endorsement or publicly disclosed legal identity.
- Use 最新 / 驗證優先 for sorting. Inspection of the actual Relay query confirmed
  `human_weighted` orders by trust tier then sequence, not engagement popularity;
  therefore 熱門 would misrepresent current behavior.
- Use the same filled blue check with 僅看已驗證 for the existing Lv.2 filter;
  its explanation explicitly identifies the Lv.2 scope. Account settings and
  board posting requirements retain explicit tier labels.
- App verification copy uses 帳號驗證 / 進階驗證. Backend identifiers and wire
  values remain unchanged. Web deployment and TestFlight are outside this change.
- Validation: existing 26 related widget/regression tests passed; the editorial
  suite passed all 10 tests after adding tap/semantics coverage and fixing the
  test's semantics-handle cleanup. Four-file analysis and diff whitespace checks
  passed. Refreshed light/dark previews show both badge tiers using fixture data.
