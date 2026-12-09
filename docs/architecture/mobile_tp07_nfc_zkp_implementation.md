# Mobile TP07 NFC/ZK Implementation

> Status: protocol foundation implemented; native card/prover integration gated
> Date: 2026-09-05
> Scope: iOS and Android Wallet plus Tris-Aura Issuer

## Outcome

Add a direct mobile path in which a TP07 natural-person certificate card signs
an Issuer challenge and the phone creates a ZK proof locally. The Issuer API has
no field for raw identity or raw card material and issues only a minimal
`TrisAuraHumanityCredential` after independent proof and holder-DID validation.

MobileMoica APP-to-APP remains a separate compatibility fallback. Its current
government relying-party contract needs server-side `id_num`; it is never
silently invoked when direct NFC/ZK is unavailable.

## Implemented foundation

- `POST /api/v1/vc/natural-person-card/challenges` returns a short-lived,
  single-use challenge bound to DID, Issuer, scope, circuit version,
  verification-key hash, and revocation root.
- `POST /api/v1/vc/natural-person-card/issue` uses strict JSON decoding and
  accepts only a proof envelope, challenge metadata, and holder signature.
- Issuer delegates cryptographic checking to a pinned verifier but retains DID
  control, freshness, replay, duplicate, and issuance policy.
- Memory and PostgreSQL challenge stores provide atomic single-use consumption.
- The Wallet method-channel contract passes only public challenge metadata to
  the native local prover and receives only the proof envelope plus pinned
  public versions.
- Wallet signs a canonical authorization containing the proof digest rather
  than copying raw proof or card data into the authorization.
- The resulting VC exposes `natural_person_card_nfc_zkp` and
  `zero_knowledge`; it contains no proof, revocation root, certificate, card
  signature, or legal identity.

## Production gates

1. Obtain and review an official, licensed TP07 NFC/APDU or supported middleware
   interface for both platforms. Do not infer APDUs from third-party examples.
2. Implement and audit the local circuit/runtime that verifies card possession,
   certificate policy, challenge binding, and an anchored revocation root.
3. Use a keyed OPRF or approved MOICA ICS pseudonymization contract for a
   non-enumerable, cross-renewal personhood input. A plain national-ID hash is
   prohibited.
4. Make MobileMoica and the direct-card path yield the same approved canonical
   duplicate input before enabling cross-method uniqueness claims.
5. Run real-card tests for supported card generations, expiry, revocation,
   locked PIN, interruption, wrong challenge/audience/scope, root rollback,
   replay, and app backgrounding on production-like iOS and Android builds.

Official boundary references:

- MOI documents TP07 NFC as a supported operation of its own MobileMoica app:
  <https://fido.moi.gov.tw/pt/main/teaching>.
- Relying-party specifications and test tooling are supplied through the
  application/UAT process rather than as an unauthenticated public mobile SDK:
  <https://fido.moi.gov.tw/pt/agency>.
- The published integration modes remain government-system modes including
  APP-to-APP: <https://fido.moi.gov.tw/files/moica_service_faq_202409v5.pdf>.

Until all gates pass, the native method channel reports unavailable and Issuer
returns `natural_person_card_unconfigured`; there is no synthetic or
raw-identity fallback.

## Constitution Review

The Engineering Constitution applies because this changes identity,
verification, Wallet, and Issuer behavior. The design keeps card secrets and raw
legal identity local, restricts network payloads and VCs to minimum disclosure,
binds issuance to a holder-controlled key, keeps duplicate material private and
domain-separated, and preserves the optional basic-identity path. The feature
must remain disabled if its personhood input is enumerable or if revocation
cannot be checked against a current anchored root. The repository-wide hardware
custody gaps listed in the compliance review remain and this implementation
does not claim global constitution compliance.
