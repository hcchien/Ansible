/// ansible_vc — Verifiable Credentials for Tris-Aura
///
/// V2.0 (active): W3C VC / VP + Passkeys + AT Protocol Lexicon signing.

library ansible_vc;

// V2.0 — Tris-Aura humanity VC verification / presentation
export 'src/tris_aura_credential.dart';
export 'src/vc_verifier.dart';
export 'src/vp_builder.dart';

// V2.0 — generic W3C VC / VP wallet flow
export 'src/verifiable_credential.dart';
export 'src/twdiw_credential.dart';
export 'src/derived_credential_request.dart';

// V2.0 — AT Protocol Lexicon
export 'src/lexicon_record.dart';
export 'src/lexicon_signer.dart';
