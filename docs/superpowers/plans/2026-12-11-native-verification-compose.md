# Native account verification and public composers

## Constitution Review

Hosted custody remains explicit; only the Core's current effective qualifications
set Lv.1/Lv.2 UI state. Public note/murmur/thread writes use signed V3 direct content
APIs and existing authorization/rate/board gates. Private notes and drafts must
not become server-staged by this change; composer drafts stay in memory.
No integrity bypass, new identity claim, raw email persistence, OAuth transfer,
ranking change, or external-host behavior is introduced. Existing isolated Issuer
verified-email HMAC deduplication applies equally to native and web completion.

The isolated Issuer remains the confidential OAuth client and retains its PKCE
verifier. Native starts a verification bound to its authenticated Core session.
A same-origin web handoff opens the existing HTTPS provider authorization and
uses the already-approved exact HTTPS callback. The browser stores only a
short-lived state marker and returns code/state through a fixed Elix app link;
no Elix session token, account DID, provider profile or email enters the browser
handoff. Native must check state, expiry, original session and provider and send
completion to Core. Callback parameters are removed from history before other
resources load. The web callback supports ordinary web verification unchanged.
No arbitrary redirect or user-supplied callback destination is accepted.

## Work

- Make native OAuth callback use the production redirect, validate provider URL,
  TTL, state and redirect. Handle cancellation/retry and qualification updates.
  Keep pending metadata in scoped secure storage for process restart; never
  persist authorization codes or provider tokens. Clear pending state on logout.
- Match native Lv.1 copy, privacy disclosure and official provider assets to Web.
  Rebuild an open verification sheet when qualifications change; hide completed
  actions. Keep optional SMS out of the default Google/GitHub path.
- Restore native Note/Murmur public composers alongside board discussions.
- Rename Chinese/English user-facing Murmur copy to 構想/Idea across Web and
  App. Retain the existing `murmur` model/API keys and stored content.
- Fix the Web static composer prompt and missing body input/payload; preserve
  entered text across review/errors and make actual publication explicit.
- Exercise callback isolation/replay/restart and public content payload tests;
  validate native UI and Web input behavior. Deploy a reviewed frontend overlay,
  preserving unrelated production code. Native changes require a new App build.

## Validation

- Native: 38 targeted tests passed (OAuth lifecycle, secure pending restoration,
  callback cancellation/retry, qualification-driven sheet updates, public
  Idea/Note/board payloads, passkeys, and existing NFC verification).
- Flutter analysis of the six affected flow/composer/test files: no issues.
- Full Web test suite passed locally; changed composer/adapter tests passed
  again after requiring Note content and rejecting personal writes on legacy rails.
- Chinese/English generated Flutter localizations refreshed; no new runtime
  dependency. Official provider logo PNGs and Google font bundled locally.
- Native TestFlight binary and real-device provider consent remain untested
  until the updated App is built and installed.

## Production release

- Cloud Build `95a561a9-e0c3-4c30-9ce0-76ef13342d71`: SUCCESS, including full
  frontend tests against the immutable production base plus reviewed overlay.
- Image: `sha256:1e257e09bdb3cddf26d6abf717a48d3dfb22c00332fc9d88cce1f0aef1a91e3e`.
- Cloud Run `ansible-web-prod-native-compose-20261211a` receives 100% traffic.
  Issuer/Core deployment, credentials and permissions unchanged.
- Live browser smoke with hcchien Lv.1: editable home textarea, Idea draft
  receives entered content, public review retains body, Note title/body inputs
  present, cancellation works. Test drafts cleared without public writes.
- Live account page still hides Google/GitHub actions for verified Lv.1.
