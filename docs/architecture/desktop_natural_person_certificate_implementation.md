# Desktop Natural-Person-Certificate Implementation Plan

> Status: In progress
> Date: 2026-08-06
> Scope: macOS Apple Silicon first; Windows follow-up; no mobile PKCS#11 path

## Outcome

Add an optional desktop verification ceremony for a Taiwan natural person
certificate. A native macOS bridge reads the card through PC/SC and asks the
card to sign an Issuer challenge. The Issuer, not the bridge, verifies the
certificate and issues the existing minimum-disclosure VC.

## Non-goals

- Replacing the mobile TW identity-provider flow.
- Requiring a government identity credential for ordinary account use.
- Bundling an unreviewed or licence-ambiguous PKCS#11 module.
- Sending card PINs, APDU traces, raw national IDs, legal names, certificate
  serials, or private keys to Dart, the Issuer logs, VC payloads, Relay, or
  AppView.

## Delivery sequence

1. **Protocol foundation (this change).** Define the challenge and attestation
   contract; add Issuer routes that are unavailable until a production
   certificate verifier and challenge store are configured. Add contract tests
   for binding, expiry, replay, and failure closure.
2. **Native macOS bridge.** Add an arm64 Swift implementation behind a Flutter
   method channel. It enumerates readers, obtains a certificate chain, and signs
   only the canonical challenge message after user PIN entry. It has no VC or
   network authority. The bridge uses the system PC/SC framework and a reviewed
   PKCS#11 adapter; its build must run with Rosetta disabled.
3. **Issuer production verifier.** Pin the accepted trust anchors and certificate
   policies, implement certificate-chain and revocation validation, verify the
   PKCS#1 signature, and integrate the approved MOICA Identity Confirmation
   Service (ICS). The public certificate contains only the final four national-
   ID digits, so its certificate serial or subject DN must not substitute for
   the existing national-ID duplicate binding. ICS must yield the Issuer-private
   canonical input used with `tw_national_id_v1`, then an independent security
   review with real cards/readers must pass.
4. **Wallet experience.** Expose “讀取自然人憑證” only on macOS when the native
   bridge self-test reports available. Show the claims to be issued, require an
   explicit confirmation, and store the returned VC using the existing encrypted
   wallet path.
5. **Release gates.** Test first- and second-generation cards and supported
   readers; test expiry, revoked certificate, missing reader, locked PIN,
   challenge replay, wrong DID/audience, and Rosetta-disabled startup. Keep the
   mobile provider available throughout rollout.

## Constitution Review

The Engineering Constitution applies. This plan preserves identity and data
autonomy because card PINs and private keys remain local; applies minimal
disclosure because only an Issuer-private, domain-separated commitment may be
retained; and preserves Sybil resistance because each active high-assurance
credential must be checked against that commitment. Any implementation that
exports raw legal identity or lets the desktop bridge issue VCs is prohibited.

## Acceptance criteria for the first production-ready release

- No issuer route treats an unverified desktop assertion as proof.
- Challenge is single-use, short-lived, DID/audience/scope-bound, and fails
  closed on any validation/revocation uncertainty.
- An approved MOICA ICS response produces the same private `tw_national_id_v1`
  duplicate-binding input used by the mobile ceremony; a certificate serial or
  last-four-digit check value never substitutes for it.
- VC and normal application logs contain no raw government-identity or card
  identifiers.
- macOS flow executes natively on arm64 with no HiPKILocalServer/Rosetta
  dependency.
- Existing mobile TW flow remains unchanged and optional.
