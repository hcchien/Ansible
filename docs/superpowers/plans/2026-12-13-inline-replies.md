# Inline replies on Web and App

## Constitution Review

Reviewed the engineering constitution and current compliance review. This change exposes an existing public reply action directly below the original post. Draft text remains in client memory until explicit publication. Session ownership, terms acceptance, server qualification/board policy, locks and moderation checks remain authoritative. No new storage, identity claims, nullifiers or federation behavior is introduced; unrelated compliance gaps remain open.

## Implementation

- Show the existing reply editor immediately on eligible single-post pages on both clients; do not automatically focus or open the keyboard.
- Reuse the native publication path for inline root replies and dialog-based nested replies. Successful inline publication clears the editor and refreshes replies without leaving the page.
- Keep Web drafts scoped to the current post and account across engagement refreshes; cancel and successful publication return to an empty visible editor.
- Verify explicit submission, failure preservation, account changes, unauthenticated/locked states, and note/idea/thread targets with relevant existing suites and focused regression cases.
- Implementation only; deployment and new binary release are separate from this request.

## Validation results

- Full Web test suite passed, including direct inline editing on thread/note/idea routes, failed submission preservation, cancel/reset, route/account isolation and stale pending submissions.
- App: 26 tests passed across engagement actions, editorial layouts and safety. Explicit publishing refreshes in place; rejected drafts remain editable; account changes clear the inline draft; guest/locked states omit it.
- Flutter analysis of the four changed Dart files: no issues found.
- Phone-size light/dark captures inspected, with no automatic keyboard focus.
- No deployment, IPA build or upload performed for this change.
