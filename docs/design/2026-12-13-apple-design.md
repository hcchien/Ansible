# Elix app and web visual refinement

Elix is a public discussion space. The presentation gives people room to read,
recognize a board and participate. Its signature remains the restrained green
accent; system typography and quiet controls support the discussion.

## Constitution Review

Read constitution V2.0 and its current compliance review before implementation.
This change adjusts presentation only. Custody disclosures, trust labels,
chronological/ranked controls and moderation explanations remain governed by
existing requirements. This is not a claim of full product compliance.

## Design decisions

Skill references: `accessibility.md`, `layout.md`, `typography.md`, `color.md`,
`designing-for-ios.md`, `buttons.md`, `dark-mode.md`, `tab-bars.md` and
`cross-platform.md` under the apple-design skill. Web uses the foundations;
Flutter translates the principles through its own theme and components.

Product choices (not Apple-prescribed colors):

| Role | Light | Dark |
| --- | --- | --- |
| Background | #FFFFFF | #1D211C |
| Elevated surface | #F2F4F0 | #242823 |
| Content | #1D211C | #F2F4F0 |
| Secondary content | #636B60 | #A5ACA0 |
| Action | #526B16 | #B2D477 |

Computed contrast: light action/white 6.05:1, light secondary/white 5.52:1,
dark action/background 9.78:1, dark secondary/elevated surface 6.42:1.
These are selected token pairs, not a full screen accessibility audit.

Reading text is 17 logical pixels, headings use size and weight, and app bar
labels become 17 instead of 10. Web controls prefer system UI fonts; Flutter retains bundled Noto Sans TC
for reliable Chinese rendering across platforms. Corners use 12 for inputs and 20 for web cards. Primary
buttons and timeline actions have at least 44 by 44 targets. Web preserves
keyboard focus and respects reduced motion and reduced transparency.

Compact and regular layouts retain existing responsive structure:

```
compact                  regular
[header / search]        [header / search              ]
[discussion feed]        [boards] [discussion] [context]
[navigation / write]             [actions]
```

The existing responsive hierarchy already suits discussion; adding a decorative
hero, content blur or extra animation would compete with the posts. None added.
Native maximum text sizes and live web rendering still need device inspection;
widget captures cover only the fixture screens exercised by the existing tests.

## Page completion

The next pass makes the shared system visible in every V3 destination. Compact
Flutter uses four standard navigation destinations and a separate compose
button; regular widths (840+) use a labeled NavigationRail. Feed cards sit on a
quiet grouped canvas with inset margins. Board entries become readable grouped
cards with their policy and audit actions preserved. Personal identity and
settings use grouped surfaces. Discussion detail is constrained to reading width;
composer fields and review share one centered form at tablet sizes.

Web uses the same reading measure and group spacing across feed, directory,
thread, discovery, profiles and account settings. Discovery and standalone
content join the existing desktop rail layout. Headers and navigation use
system fonts; content is the signature, with green reserved for actions and
selected states. No new animation is needed.

Compact: header → page heading → controls → inset content → four tabs, separate
compose action. Regular: header → labeled rail | heading/controls/content.

Constitution Review: presentation changes preserve public anonymous reading,
existing publication confirmation, minimum posting tier, separate Lv.1/Lv.2
labels, hosted-custody disclosures and moderator log access. No storage,
qualification, ranking algorithm, identity, or publication authorization changes.
The product-specific choice is a calm discussion notebook, not a marketing page;
remove repeated decorative kickers rather than adding glass to content.

## Verification and delivery

- Flutter analysis passed for the four changed V3 screen/theme files and the
  expanded layout test.
- The layout suite passed 16 tests, including 320px and 1024px destinations and
  settings (also rechecked at 2× text on the 320px window), light/dark feeds, inline replies, publication confirmation, and
  keyboard access to the composer. Thirty additional existing tests passed for
  subscriptions, engagement, OAuth composition, pagination, notifications and
  the V3 shell.
- The full web `npm test` passed. Browser inspection used local fixture data for
  home, boards, board detail, thread, standalone content, discovery, profile,
  account and composer at 320, 768 and 1440px. No horizontal overflow or content
  extending past the viewport was found. The 768px checks used dark appearance.
- Desktop composer width was measured as 720px inside the feed. Keyboard Tab
  reached its textarea with a visible focus outline.
- App fixture captures are in `deliverables/app-redesign/`. These demonstrate
  actual Flutter widgets, not a newly released build. Web checks used the actual
  renderers/CSS, with fixture records and no production writes.

HIG rationale: `tab-bars.md › Best practices` separates destinations from
commands; `sidebars.md › Best practices` and `layout.md › Best practices` guide
adaptation to available space. `sheets.md › Best practices` supports explicit
cancellation, and `dark-mode.md › Best practices` requires legible content in both
appearances. Palette and corner choices remain Elix design decisions.

No deployment, TestFlight upload or Git commit was performed. Physical-device
VoiceOver and the largest OS accessibility sizes still require device testing;
fixture checks are not a complete accessibility certification.
