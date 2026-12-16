# Consistent post cards and board context

## Constitution Review

Presentation-only changes to existing public content. The constitution and compliance review were read earlier in this session. Keep signature/verification meaning, moderation controls, public reading and publication gates unchanged. Resolve board labels from existing public board metadata; do not add per-post reads or expose private subscription data. No storage, identity, ranking or backend changes.

## Scope

Use consistent card content typography, author/time layout and actions for board and personal posts across Web and App. Show a compact board-name source label on board content in mixed/home/discovery/profile feeds, resolving canonical and legacy board IDs from the existing directory. Missing metadata falls back to the actual board ID. Personal content must never inherit an unrelated board label. Keep board locks, polls, reporting and reaction/reply actions intact.

## Validation

Run Web regression suite and relevant Flutter tests. Check board-name aliases, absent metadata, personal posts without labels, and shared typography. Inspect phone-size light/dark previews. No deployment or IPA build is included in this implementation step.

## Results

- Web regression suite passed (`npm test`), including canonical/legacy board IDs, missing metadata, escaping, personal cards without board labels, board-page context and profile-card rendering.
- All 31 targeted Flutter tests passed across editorial redesign, engagement actions, board subscriptions and progressive feeds.
- Flutter analysis of both changed screens and the updated test file reported no issues; scoped `git diff --check` passed.
- Inspected light and dark phone previews: board names appear below the author, personal cards have no board label, and content typography and action placement remain consistent.
- Board metadata is reused from the existing directory; no per-post requests were added. This change has not been deployed or packaged into an IPA.
