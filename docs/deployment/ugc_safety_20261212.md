# V3 UGC safety remediation — 2026-12-12

> 此文件為歷史紀錄。文中舊的 TestFlight 腳本 `elix_testflight_20261212_ugc_safety.sh` 已移除（可從 commit `59cefe03` 查閱）。目前請使用 `scripts/release/elix_testflight.sh`，預設只建置。參見 [iOS TestFlight 發布](ios-testflight.md)。

Apple rejected 1.0.17 (2026121202), submission
`de96b45e-26a6-4956-834f-716967735723`, under guideline 1.2. The V3 app
bypassed the legacy terms checkpoint and safety actions. This is a functional
remediation, not a response asserting the old build already complied.

## Implemented behavior

- Sign in / Sign up always presents unchecked zero-tolerance Terms before the
  account form or Passkey ceremony. Cancel returns to public reading. Existing
  sessions must accept the current terms before posting, replying, reacting,
  or creating a board. Agreement persistence failure does not proceed.
- The shared V3 post/reply card has a visible overflow menu: Report content and
  Block and report user. Self-report/block actions are omitted. Any signed-in
  account, including Lv.0, may report without OAuth or NFC verification.
- Block preferences and the report outbox are persisted in secure storage,
  scoped to Core origin and account. Blocking hides all loaded author cards
  before waiting for the network. Feed refreshes, late engagement responses,
  board cards, profile cards and detail replies use the same author filter.
- Failed reports remain queued. App resume, refresh, login and the Safety and
  blocked users screen retry delivery. One failed target does not stop other
  queued reports. Switching accounts cannot send the old account's report with
  the new account's token. Unblock is available in Settings → Safety and blocked
  users. Blocks are local to this account on this device, not cross-device sync
  or a global moderation decision.
- Native `POST /api/v3/safety/reports` requires a Bearer hosted session. The
  server derives reporter identity and looks up the current public target's
  author. Private/deleted/inaccessible targets, self-reporting, invalid reasons,
  forged identity fields and notes over 2,000 characters are rejected. The
  existing report rate limiter applies to new events; retries return the same
  open receipt without consuming additional report tokens.
- Current report reason codes, including `suspected_misinformation` (疑似假資訊) and
  `suspected_automated_or_ai_account` (疑似自動化或 AI 帳號), are listed in
  [the report reasons API contract](../protocol/report-reasons-api.md). Since 2026-12-30 this endpoint also accepts Web cookie sessions
  with an allowlisted Origin; see the same contract for routing and deduplication.
- Intake persists in `safety_events`; `ELIX_SAFETY_REPORT_RECEIVED event_id=N`
  signals operator notification. Private notes are excluded from receipts and
  SQL insert logging. No content or account is automatically deleted/downgraded.

## Validation

- Complete Relay suite: **614 passed**.
- Native regression coverage: **83 tests passed across the regression run and
  focused rerun**; the last focused safety run passed all seven cases. Includes
  unchecked terms/cancel, report delivery, immediate block with unresolved HTTP,
  failed delivery/retry/unblock, restart/Core/account isolation, session races,
  delayed engagement and feed refresh.
- Release-script `flutter analyze --no-pub` on **27 files: no issues found**.
  The initial direct Analyzer API check omitted lint registration and missed
  ten `curly_braces_in_flow_control_structures` diagnostics. After the user's
  Terminal run exposed these, all ten branches were wrapped in braces and the
  exact release analysis command passed. Safety/engagement regression rerun:
  **12 passed**. No lint rule or release check was disabled.
- Release shell syntax and `git diff --check` pass.
- Production candidate and public domain checks: readyz 200, lightweight public
  explore 200, unauthenticated safety POST 401 with `native_session_required`.
  No production user was reported or blocked by these checks.

## Backend rollout

- Project `elix-498805`, region `asia-east1`.
- Cloud Build `e7eda99d-68da-4a6d-b9b0-5ae1c1749ee2`: SUCCESS.
- Relay `ansible-relay-prod-00104-ced`: 100% traffic.
- Image `asia-east1-docker.pkg.dev/elix-498805/ansible/ansible-relay@sha256:149221d6097e36214474a18e84c9e42dfa153a5ad62300942afc600368de4c34`.
- Scoped overlay of the previous production image; exactly three existing
  modules replaced. No database migration or Web deployment in this rollout.
- Recipe, hashes and smoke results: `scripts/release/ugc-safety-20261212/`.
- Rollback: route Relay back to `ansible-relay-prod-00101-jad`. Keep the additive
  notification policy and existing safety records; do not erase reports.

## Operator notifications and handling

The user selected `support@reviz.tw` as recipient. Configured:

- Channel: `projects/elix-498805/notificationChannels/15323359275553875187`.
- Policy: `projects/elix-498805/alertPolicies/9761154759537000783`.
- Policy title: **Elix user reports and blocks**.
- Notification test uses **event_id=0**, logs `elix-safety-notification-test`,
  and does not create a safety intake record or accuse a user.

**Delivery confirmation is pending.** The test log is present and the policy
and email channel are enabled. Do not claim inbox delivery until verified.
Cloud Monitoring alerts have rate/volume limits; operators must inspect the
entire durable open queue, not assume one email per report. Do not treat email
delivery or a user block as a moderation decision.

Using an authorized production database session, inspect:

```sql
SELECT id, event_type, reporter_did, subject_did, target_kind, target_ref,
       reason_code, note, inserted_at
FROM safety_events
WHERE status = 'open'
ORDER BY id;
```

New native references use `entity_type:entity_id`; use the first colon to
separate type from ID. Inspect the referenced content in an authorized operator
session. Triage reports promptly, act through the existing host-scoped,
reason-coded moderation mechanisms, and mark the intake actioned/dismissed
only after documenting the decision. Do not copy notes or personal identifiers
into public logs, email, or review recordings. Reports whose target disappeared
before receipt remain queued locally; operators can also receive reports via
the published support address.

## Native release and review gates

Prepared next build: **1.0.17 (2026121203)**. The archive attempt was blocked by
the tool sandbox: Xcode could not write
`Library/Caches/org.swift.swiftpm/manifests/ManifestLoading/swoir.dia`.
The subsequent normal-Terminal run successfully uploaded 2026121203 at
19:39 Asia/Taipei (verified from upload.log and IPA metadata). Apple processing
and physical-device recording are still unverified. The command used was:

```bash
# Historical command for this build (retired)
# bash /Users/hcchien/code/Ansible/scripts/release/elix_testflight_20261212_ugc_safety.sh
```

The script reruns analysis/tests, builds with production config, checks bundle,
version, signature and entitlements, then uploads with build numbering fixed.
After App Store Connect processing, verify the selected build is 2026121203.

Apple explicitly requires a **screen recording captured on a physical device**.
Simulator captures, widget test screenshots and this test report do not satisfy
that request. Capture the new TestFlight build on iPhone/iPad:

1. Sign out, begin device screen recording, tap Sign in / Sign up. Show the
   zero-tolerance text, unchecked checkbox and disabled Continue button. Open
   Terms if useful, return, check agreement, continue and sign in with Passkey.
2. Open an author-approved test post. Choose **… → Report content**, select
   **Other**, note `App Review demonstration`, and submit. Show delivery status.
3. Choose **… → Block and report user** on that test author's content. Confirm
   and show the post plus other visible posts/replies by the same author
   disappearing immediately. Refresh to show they remain hidden.
4. Optionally open **Settings → Safety and blocked users**, show the pending
   count and Unblock. Do not expose unrelated personal messages or credentials.

Attach the actual recording to the review conversation, or use a reviewer-
accessible recording URL. Include that same accessible URL in App Review
Information → Notes. Then replace the rejected build, verify all 12 existing
store localizations remain present, and submit. Do not submit with a placeholder
video URL or say evidence is attached before it is.

### Draft reviewer response — complete gates before sending

> Thank you for your review. Build 1.0.17 (2026121203) addresses Guideline 1.2.
> Before registration or login, users must explicitly accept Terms that prohibit
> objectionable content and abusive behavior. Every post and reply provides
> Report content and Block and report user in its overflow menu. Blocking hides
> that author's content immediately and submits a reason-coded report to our
> operator. Reports are retained for retry if the network is unavailable.
> Users can manage blocked authors in Settings → Safety and blocked users.
>
> Physical-device recording: [REPLACE WITH ACTUAL ACCESSIBLE RECORDING URL]
>
> The recording demonstrates the pre-authentication Terms agreement, reporting,
> and blocking with immediate content removal. The same recording link is
> included in App Review Information → Notes.

This is a draft only; no reviewer response or resubmission was sent during this
remediation. The existing 12 localized store listings are unchanged.

## V3 operator inbox (P12, 2026-12-27)

Apply migration 20261227000000 before activating the new Relay. Set
`ELIX_SAFETY_ADMIN_DIDS` on the Core service to a comma-separated list of
explicitly authorized hosted DIDs. Unset means no access. Verify each DID
against its current account before granting access. Remove the DID to revoke
access and verify the serving revision. Do not authorize by handle, inherited
legacy identities or board roles.

Refresh the signed-in web session. Open Notifications or #/moderation. The
pending count follows the open queue even when personal notifications are
marked read. Review private notes outside screen recordings. Record an internal
reason to resolve or dismiss. Removal additionally requires board authority and
a separate public reason. Missing previews do not imply a violation.
Use the existing alert as a fallback only. Test the complete isolated flow
with P12_HTTP=1 python3 scripts/release/v3_isolated.py.
