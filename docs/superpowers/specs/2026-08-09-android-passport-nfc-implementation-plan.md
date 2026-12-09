# Android Passport NFC Implementation Plan

## Goal

Add Android eMRTD passport reading to the existing Passport NFC credential
issuance flow. The Android result must have the same public contract as iOS:
only DG1 and SOD bytes plus verified booleans are passed to Flutter, and the
existing ZK proof and Issuer issuance flow remains unchanged.

## Constitution Review

This change touches identity, verification, credentials, and local storage.
It is permitted only with these constraints:

- Raw MRZ, DG1, SOD, APDUs, document number, dates, and chip data remain
  in-process on the device and are never logged, persisted, synchronised, or
  sent to Relay or Issuer.
- Android must fail closed: no Passport VC issuance is allowed unless passive
  authentication verifies both the SOD document signature and DG1 hash, and
  the document signer chains to the packaged CSCA trust anchor.
- The Issuer receives the existing ZK proof and privacy-preserving duplicate
  commitments only; this work must not change the Issuer request schema.
- NFC remains an explicit, user-initiated capability. A device without NFC,
  or a document/reader failure, must expose no partial or lower-assurance
  credential path.

These constraints implement the Constitution's identity autonomy, data
autonomy, minimal-disclosure verification, and Sybil-resistance requirements.

## Delivery Steps

1. Add the Android NFC manifest feature/permission and a single-session,
   foreground reader-mode bridge for `elix/passport_nfc`.
2. Use a maintained eMRTD implementation with PACE/BAC, secure messaging,
   EF.COM/DG1/SOD reading, and passive-authentication support. Pin its version
   and review its transitive cryptographic dependencies.
3. Load the packaged Taiwan CSCA list only into memory, parse the resulting
   SOD and DG1, and require document-signature, DG1-hash, and CSCA-chain
   verification before returning data to Flutter.
4. Build a pinned Android Rust `cdylib` from the same `noir_rs`/
   Barretenberg release as iOS Swoirenberg. Expose only
   `initialize_srs`/`prepare`/`prove`/`verify`/`clear` through a category-only
   JNI response boundary. The Android input planner must run the reviewed
   bundled runtime without a WebView network bridge, then obtain and pin public
   circuit packages exactly as iOS does.
5. Extend the shared Dart platform bridge to permit Android, map native errors
   to the existing privacy-safe error codes, and set Android `passportNfc` to
   true only when the reader, planner, and native proof bridge are complete.
   The pinned Barretenberg 5 backend supports only 64-bit Android (`arm64-v8a`
   and `x86_64`); 32-bit Android must report Passport NFC as unavailable and
   fail closed, rather than using a non-equivalent prover.
6. Add unit tests for capability and channel result/error parsing, compile an
   Android release build, and run a physical-device test with a supported
   passport before enabling the Play production track.

## Non-goals

- Desktop NFC support.
- Reading DG2/face images, DG14/DG15, or retaining full chip data.
- Sending the MRZ, passport number, APDU traces, or trusted-CSCA diagnostics
  to application logs, analytics, Relay, or Issuer.
