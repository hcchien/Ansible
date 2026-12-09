import 'dart:convert';

import 'package:ansible_did/ansible_did.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import 'vc_issuer_client.dart';

const naturalPersonCardScope = 'elix-tw-natural-person-card-personhood-v1';

/// The only artifact allowed to cross from the native TP07/ZK runtime into
/// Dart. Card certificates, legal identity, PINs, signatures and APDU traces
/// remain private witness material inside the local runtime.
class NaturalPersonCardLocalProof {
  const NaturalPersonCardLocalProof({
    required this.proofEnvelope,
    required this.circuitVersion,
    required this.verificationKeyHash,
    required this.revocationRoot,
  });

  final Map<String, Object?> proofEnvelope;
  final String circuitVersion;
  final String verificationKeyHash;
  final String revocationRoot;
}

abstract interface class NaturalPersonCardLocalProver {
  Future<bool> isAvailable();

  Future<NaturalPersonCardLocalProof> createProof(
    NaturalPersonCardIssuanceChallenge challenge,
  );
}

/// Native boundary for the reviewed TP07 adapter and proof runtime.
///
/// No Dart fallback exists. Missing native code, unsupported cards, unavailable
/// revocation inputs, or proof failures keep issuance disabled.
class MethodChannelNaturalPersonCardLocalProver
    implements NaturalPersonCardLocalProver {
  const MethodChannelNaturalPersonCardLocalProver({
    MethodChannel channel = const MethodChannel('elix/natural_person_card_zkp'),
  }) : _channel = channel;

  final MethodChannel _channel;

  @override
  Future<bool> isAvailable() async {
    try {
      return await _channel.invokeMethod<bool>('isAvailable') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<NaturalPersonCardLocalProof> createProof(
    NaturalPersonCardIssuanceChallenge challenge,
  ) async {
    final raw = await _channel
        .invokeMapMethod<String, Object?>('createProof', <String, Object?>{
          'challenge_id': challenge.challengeId,
          'challenge_nonce': challenge.nonce,
          'did': challenge.did,
          'issuer': challenge.issuer.toString(),
          'scope': challenge.scope,
          'circuit_version': challenge.circuitManifestVersion,
          'verification_key_hash': challenge.verificationKeyHash,
          'revocation_root': challenge.revocationRoot,
        });
    if (raw == null ||
        raw.keys.toSet().difference(const {
          'proof_envelope',
          'circuit_version',
          'verification_key_hash',
          'revocation_root',
        }).isNotEmpty) {
      throw const FormatException('Invalid natural-person-card proof result.');
    }
    final envelope = raw['proof_envelope'];
    if (envelope is! Map) {
      throw const FormatException(
        'Missing natural-person-card proof envelope.',
      );
    }
    final proofEnvelope = Map<String, Object?>.from(envelope);
    if (_containsRawCardWitnessField(proofEnvelope)) {
      throw const FormatException(
        'Native proof result exposed forbidden card witness material.',
      );
    }
    return NaturalPersonCardLocalProof(
      proofEnvelope: proofEnvelope,
      circuitVersion: raw['circuit_version'] as String? ?? '',
      verificationKeyHash: raw['verification_key_hash'] as String? ?? '',
      revocationRoot: raw['revocation_root'] as String? ?? '',
    );
  }
}

class NaturalPersonCardIssuanceService {
  NaturalPersonCardIssuanceService({
    VcIssuerClient? issuerClient,
    NaturalPersonCardLocalProver? localProver,
    DidSigner? holderSigner,
  }) : _issuerClient = issuerClient ?? VcIssuerClient(),
       _localProver =
           localProver ?? const MethodChannelNaturalPersonCardLocalProver(),
       _holderSigner = holderSigner ?? DidSignerImpl();

  final VcIssuerClient _issuerClient;
  final NaturalPersonCardLocalProver _localProver;
  final DidSigner _holderSigner;

  Future<bool> isAvailable() => _localProver.isAvailable();

  Future<Map<String, dynamic>> issue({required String holderDid}) async {
    if (!await _localProver.isAvailable()) {
      throw StateError('Natural-person-card NFC/ZK is unavailable.');
    }
    final challenge = await _issuerClient.requestNaturalPersonCardChallenge(
      did: holderDid,
    );
    if (challenge.did != holderDid ||
        challenge.issuer != _issuerClient.expectedIssuerOrigin ||
        challenge.scope != naturalPersonCardScope ||
        !challenge.expiresAt.isAfter(DateTime.now().toUtc())) {
      throw StateError(
        'Issuer returned an invalid natural-person-card challenge.',
      );
    }
    final proof = await _localProver.createProof(challenge);
    if (proof.circuitVersion != challenge.circuitManifestVersion ||
        proof.verificationKeyHash != challenge.verificationKeyHash ||
        proof.revocationRoot != challenge.revocationRoot) {
      throw StateError('Local proof does not match the Issuer challenge.');
    }
    final proofJSON = jsonEncode(proof.proofEnvelope);
    if (utf8.encode(proofJSON).length > 1 << 20 ||
        _containsRawCardWitnessField(proof.proofEnvelope)) {
      throw StateError('Local proof exposed forbidden card witness material.');
    }
    final authorization = <String, String>{
      'protocol': 'elix-natural-person-card-issuance-v1',
      'action': 'issue',
      'did': holderDid,
      'challenge_id': challenge.challengeId,
      'challenge_nonce': challenge.nonce,
      'issuer': challenge.issuer.toString(),
      'scope': challenge.scope,
      'revocation_root': challenge.revocationRoot,
      'zkp_proof_sha256': sha256.convert(utf8.encode(proofJSON)).toString(),
      'zkp_circuit_version': proof.circuitVersion,
      'verification_key_hash': proof.verificationKeyHash,
    };
    final signature = await _holderSigner.sign(
      utf8.encode(jsonEncode(authorization)),
    );
    final credential = await _issuerClient.issueNaturalPersonCardCredential(
      did: holderDid,
      challengeId: challenge.challengeId,
      challengeNonce: challenge.nonce,
      proofEnvelope: proof.proofEnvelope,
      zkpCircuitVersion: proof.circuitVersion,
      verificationKeyHash: proof.verificationKeyHash,
      revocationRoot: proof.revocationRoot,
      holderSignature: signature.hex,
    );
    final subject = credential['credentialSubject'];
    if (subject is! Map ||
        subject['id'] != holderDid ||
        subject['humanVerified'] != true ||
        subject['assuranceMethod'] != 'natural_person_card_nfc_zkp' ||
        subject['disclosureModel'] != 'zero_knowledge') {
      throw StateError(
        'Issuer returned an invalid natural-person-card credential.',
      );
    }
    return credential;
  }
}

bool _containsRawCardWitnessField(Object? value) {
  if (value is Map) {
    for (final entry in value.entries) {
      final key = entry.key.toString().toLowerCase().replaceAll(
        RegExp('[_-]'),
        '',
      );
      if (const {
        'nationalid',
        'legalname',
        'certificate',
        'certificateserial',
        'cardsignature',
        'pin',
        'apdu',
        'subjectdn',
      }.contains(key)) {
        return true;
      }
      if (_containsRawCardWitnessField(entry.value)) return true;
    }
  } else if (value is Iterable) {
    for (final child in value) {
      if (_containsRawCardWitnessField(child)) return true;
    }
  }
  return false;
}
