# V3 composer drafts

## Constitution Review

- Web and Flutter use the signed-in hosted account at its existing trust tier. Guest text in the Flutter editor stays in memory until sign-in. A successful verification never submits a draft.
- Web stores encrypted editor fields in IndexedDB with a non-exportable Web Crypto key. Flutter uses platform secure storage. Account and destination identifiers index records. Saving and restoring do not send the draft to Relay. Same-origin scripts can use the browser key, so users on shared devices should discard local copies on logout.
- A session DID and destination identify the draft. No identity documents, biometrics, credential proofs, signing keys, or new identity claims are requested. Draft text does not enter logs, AppView or federation. Explicit publication submits the reviewed public content and expected author to the existing content API.
- Posting policy, integrity checks, moderation, rate limits, ranking, verification, export and guest browsing are unchanged. No new host or nullifier is introduced. Retry identifiers are random per publication.
- Keep server sync off. This Relay lacks the draft, consent and key-envelope endpoints. Before enabling cross-device storage, verify compatible key recovery, explicit consent, encrypted payload interoperability, bounded retention and deletion on publication or expiry. The verification handoff dialog remains page-only.

## Regression checks

Run `npm test` and `npm run build` in `ansible_distribution_frontend`. With Playwright Core and Chrome available, run `node tools/elix_p2/v3_composer_browser.mjs` from the repository root. The browser test uses a synthetic session and intercepts requests locally.

Run `flutter test test/v3_*test.dart test/composer_draft_test.dart` in `ansible_node/app`. The live safety HTTP test requires a separately configured test Relay.
