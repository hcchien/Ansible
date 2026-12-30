# iOS Passkey sign-in correction

> 更新：此文件為歷史紀錄。文中舊的 TestFlight 腳本 `elix_testflight_20261210_passkey_fix.sh` 已移除（可從 commit `59cefe03` 查閱）。目前請使用 `scripts/release/elix_testflight.sh`，預設只建置；參見 [iOS TestFlight 發布](../deployment/ios-testflight.md)。

## Evidence and change

After App Attest configuration was corrected, the user confirmed TestFlight
registration succeeds. A later sign-in shows the raw
`PasskeyAuthCanceledException` message before Face ID completes.

The installed passkeys 2.23.1 adapter constructs authentication requests with
`preferImmediatelyAvailableCredentials=true` by default. Apple documents that
this option can return a canceled result when no matching local credential is
immediately available. Cancellation alone does not prove the user dismissed the
prompt, nor establish the exact device-side cause of this report.

The explicit login action now sets that flag to false, enabling the complete
system credential picker and supported cross-device options. Server RP ID,
challenge, allowed credentials and user-verification requirements are preserved.
The login sheet no longer filters login using a hidden, previously entered
registration handle. Mode changes and duplicate submissions stay disabled while
an authentication is pending. Cancellation, missing credentials and timeouts get
localized, actionable messages rather than raw exception class names; cancellation
never triggers automatic account creation or bypasses verification. A dismissed
sheet is not updated after an asynchronous failure.

Onboarding text now describes hosted custody and cross-device account use without
claiming completed content/key export functionality.

## Constitution Review

This is the existing hosted-custody login flow, at the existing account trust
tier. Only the ordinary opaque WebAuthn assertion and native App Attest proof
leave the device for the configured Core verifier. Private keys and biometric
data remain with the OS; no new credential logging, nullifier, qualification,
ranking or moderation changes are introduced. Server verification, App Attest,
and session gates remain mandatory. Public browsing and existing self-custody
boundaries are unchanged. External-host compliance does not apply to this
first-party UI correction. The constitution and current compliance review were
read; this does not claim full repository compliance or shipped export features.

## Validation and release status

- Dart analysis of the adapter, auth sheet and new regression test: no issues.
- `git diff --check` and release-script `bash -n`: passed.
- Added regression coverage for the native picker flag while preserving RP ID
  and user-verification policy; hidden-handle removal; disabled pending controls;
  safe cancellation, no session verification after cancellation, and retry.
- Flutter execution is blocked because this environment cannot write the SDK
  cache. Computer Use also rejected access to Terminal for safety reasons.
  Widget tests have not run, and no corrected IPA has been uploaded.
- Prepared `scripts/release/elix_testflight_20261210_passkey_fix.sh` for
  1.0.17 (2026121002). Its default mode runs analysis and the affected Flutter
  suites, builds and checks the production-signed IPA/archive, then uploads via
  the existing Xcode account. Any failed test/check stops the script.
- Run the script in the user's normal Terminal. Then confirm Apple processing,
  install the new TestFlight build, and validate a real-device login. The current
  installed 2026121001 build is not changed by these workspace edits.

References:
- https://developer.apple.com/videos/play/wwdc2022/10092/
- https://developer.apple.com/documentation/authenticationservices/asauthorizationcontroller/requestoptions/preferimmediatelyavailablecredentials

## User-run release check follow-up

The user ran the release script: analysis passed and the affected Flutter suites
reported 12 passed, 1 failed. The sole failure was an outdated fallback-hint
expectation in `v3_thin_client_test.dart` (`web_turnstile_available` instead of
the implemented `web_recaptcha_available`). Corrected that expectation; no
other Turnstile references remain in the App unit/integration tests. The new
Passkey regression tests passed in that run. The script stopped before build
and upload as intended. Rerun the same script to verify the corrected suite
before releasing; no successful upload is claimed.

## Follow-up: unknown credential after installing the corrected build

The user reports rebuilding and installing the updated App. Native Passkey
selection now completes, but Core returns 401 `unknown_credential`.
Read-only diagnostics found the reported account exists and has exactly one
registered credential for RP `elix.cool`, labeled `Web Passkey`, created at
2026-12-10 17:34:51 Asia/Taipei, with no subsequent successful login recorded
on that credential at the time of inspection. A separate mobile registration
returned 201 at 17:40:04; request logs alone do not identify its account.
The reported 401 occurred at 18:00:48 on Core revision 00072-tuw.

Registration and assertion adapters use the same base64url credential encoding.
The API's unknown-credential result precedes signature verification. Evidence
points to selecting a different locally saved credential, potentially from an
earlier failed registration, rather than Face ID versus Touch ID incompatibility.
The user's Mac password-manager choice is still unknown. Do not delete local
Passkeys, rebind an unknown credential, reset the account, or weaken the gate.
First identify the registered credential's password manager and use its supported
synchronization/cross-device path.

During diagnosis another deployment briefly enabled maintenance; Core later
served revision 00077-foj with maintenance false. No deployment, IAM or account
mutation was made by this diagnosis. Read-only execution
`ansible-relay-prod-migrate-8znfq` overrode job arguments to query only the reported
account's creation time and credential label/timestamps inside a READ ONLY
transaction. No migration ran and no credential ID, public/private key, assertion,
or session token was printed.

## Confirmed credential-provider mismatch

The user subsequently completed sign-in in Chrome by selecting Google Password
Manager, while selecting Apple Passwords in Arc returned `unknown_credential`.
The new Chrome tab visibly showed authenticated account `hcchien`. This confirms
that the usable registered credential is available through Google Password
Manager; the selected Apple credential is different and unregistered. Its origin
(for example, a failed earlier registration) remains unproven.

For iPhone, Google's current official documentation supports Google Password
Manager passkeys on iOS 17+ with Chrome signed in to the same Google account,
password/passkey synchronization enabled, and Chrome enabled as an AutoFill
provider. The user can select that credential in Elix's system picker. Actual
TestFlight success with this provider has not yet been observed. Using a new
Apple-managed credential for the same account would require an authenticated
additional-Passkey enrollment flow, which the current account UI does not offer.
No account reset, credential deletion or server-side rebinding was performed.

References:
- https://support.google.com/chrome/answer/13168025?co=GENIE.Platform%3DiOS&hl=zh-Hant
- https://support.google.com/chrome/answer/95606?co=GENIE.Platform%3DiOS&hl=zh-Hant

## Account deletion requested and confirmed by the user

On 2026-12-10 the user explicitly requested deletion of `hcchien` and `hcc129`,
then confirmed permanent deletion after reviewing the affected data. The
read-only preflight found no content, drafts or other related DID records beyond
the account, credential, session and identity tables. The guarded transaction
matched both exact account IDs/handles/DIDs, aborted on unexpected related data,
and verified zero remaining account/session/credential/identity rows before
commit.

Execution `ansible-relay-prod-migrate-9qctp` completed successfully at
18:49:38 Asia/Taipei. Its per-execution `eval` override ran the deletion rather
than migrations. Deleted: 2 hosted accounts, 2 Passkey registrations, 3 sessions,
13 WebAuthn challenges, 2 DID account indexes and 2 verified-DID indexes.
No email challenges existed. Prepared script SHA-256:
`f116754c14011c70c4dda3e833378bf45407df52769cdf7bd8f3a34a55d65005`.

After commit, the public login-options API returned 404 `account_not_found`
for each handle, and reloading the previously authenticated Chrome account page
returned anonymous/read-only state. Google/Apple password-manager copies were
not deleted. Earlier account-binding observations above are historical; both
accounts have now been removed from the active production database.
