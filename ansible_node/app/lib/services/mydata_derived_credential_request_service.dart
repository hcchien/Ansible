import 'dart:convert';
import 'dart:io';

import 'package:ansible_did/ansible_did.dart';
import 'package:ansible_vc/ansible_vc.dart';

import 'mydata_vault.dart';

class MyDataDerivedCredentialException implements Exception {
  const MyDataDerivedCredentialException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'MyDataDerivedCredentialException($code): $message';
}

class MyDataDerivedClaimOption {
  const MyDataDerivedClaimOption({
    required this.claim,
    required this.purpose,
    required this.consentVersion,
    required this.labelZh,
    required this.labelEn,
  });

  final MinimalDerivedClaim claim;
  final String purpose;
  final String consentVersion;
  final String labelZh;
  final String labelEn;
}

/// The initial allow-list is intentionally narrow. Other MyData documents may
/// be added only after their government proof and predicate contract are
/// specified and verified by the Issuer.
abstract final class MyDataDerivedCredentialPolicy {
  static const _householdOptions = <MyDataDerivedClaimOption>[
    MyDataDerivedClaimOption(
      claim: MinimalDerivedClaim.ageOver18,
      purpose: 'prove_age_over_18',
      consentVersion: 'mydata-derived-v1',
      labelZh: '證明已滿 18 歲',
      labelEn: 'Prove age 18 or older',
    ),
    MyDataDerivedClaimOption(
      claim: MinimalDerivedClaim.nationalityVerified,
      purpose: 'prove_nationality',
      consentVersion: 'mydata-derived-v1',
      labelZh: '證明國籍',
      labelEn: 'Prove nationality',
    ),
  ];

  static List<MyDataDerivedClaimOption> optionsFor(String documentId) =>
      documentId == 'mydata-household' ? _householdOptions : const [];

  static MyDataDerivedClaimOption requireOption(
    String documentId,
    MinimalDerivedClaim claim,
  ) => optionsFor(documentId).firstWhere(
    (option) => option.claim == claim,
    orElse: () => throw const MyDataDerivedCredentialException(
      'unsupported_claim',
      'This MyData source cannot support the requested minimal claim.',
    ),
  );
}

class MyDataDerivedChallenge {
  const MyDataDerivedChallenge({
    required this.challengeId,
    required this.nonce,
    required this.holderDid,
    required this.audience,
    required this.expiresAt,
    required this.sourceKind,
    required this.sourceDigest,
    required this.requestedClaim,
    required this.purpose,
    required this.consentVersion,
  });

  final String challengeId;
  final String nonce;
  final String holderDid;
  final Uri audience;
  final DateTime expiresAt;
  final String sourceKind;
  final String sourceDigest;
  final MinimalDerivedClaim requestedClaim;
  final String purpose;
  final String consentVersion;

  factory MyDataDerivedChallenge.fromJson(Map<String, dynamic> json) {
    try {
      DerivedCredentialRequest.rejectUnsafePayload(json);
      return MyDataDerivedChallenge(
        challengeId: json['challenge_id'] as String,
        nonce: json['nonce'] as String,
        holderDid: json['holder_did'] as String,
        audience: Uri.parse(json['audience'] as String),
        expiresAt: DateTime.parse(json['expires_at'] as String).toUtc(),
        sourceKind: json['source_kind'] as String,
        sourceDigest: json['source_digest'] as String,
        requestedClaim: MinimalDerivedClaim.values.byName(
          json['requested_claim'] as String,
        ),
        purpose: json['purpose'] as String,
        consentVersion: json['consent_version'] as String,
      );
    } on Object {
      throw const MyDataDerivedCredentialException(
        'invalid_challenge',
        'Issuer returned an invalid derived-credential challenge.',
      );
    }
  }
}

abstract interface class MyDataDerivedChallengeProvider {
  Uri get expectedDerivedAudience;

  Future<MyDataDerivedChallenge> requestMyDataDerivedChallenge({
    required String holderDid,
    required String sourceKind,
    required String sourceDigest,
    required MinimalDerivedClaim requestedClaim,
    required String purpose,
    required String consentVersion,
  });
}

class MyDataEvidenceReceipt {
  const MyDataEvidenceReceipt({
    required this.sessionId,
    required this.status,
    required this.sourceDigest,
    required this.verifiedAt,
    required this.certificateSha256,
    required this.dataFileCount,
  });

  final String sessionId;
  final String status;
  final String sourceDigest;
  final DateTime verifiedAt;
  final String certificateSha256;
  final int dataFileCount;

  factory MyDataEvidenceReceipt.fromJson(Map<String, dynamic> json) {
    try {
      final receipt = MyDataEvidenceReceipt(
        sessionId: json['session_id'] as String,
        status: json['status'] as String,
        sourceDigest: json['source_digest'] as String,
        verifiedAt: DateTime.parse(json['verified_at'] as String).toUtc(),
        certificateSha256: json['certificate_sha256'] as String,
        dataFileCount: json['data_file_count'] as int,
      );
      if (receipt.status != 'verified' ||
          !RegExp(r'^[0-9a-f]{64}$').hasMatch(receipt.sourceDigest) ||
          !RegExp(r'^[0-9a-f]{64}$').hasMatch(receipt.certificateSha256) ||
          receipt.sessionId.isEmpty ||
          receipt.dataFileCount <= 0) {
        throw const FormatException('Invalid evidence receipt');
      }
      return receipt;
    } on Object {
      throw const MyDataDerivedCredentialException(
        'invalid_evidence_receipt',
        'Issuer returned an invalid government-evidence receipt.',
      );
    }
  }
}

class MyDataEvidenceAuthorization {
  const MyDataEvidenceAuthorization({
    required this.holderDid,
    required this.challenge,
  });

  final String holderDid;
  final MyDataDerivedChallenge challenge;

  Map<String, Object?> toJson() => {
    'protocol': 'elix-derived-evidence-v1',
    'action': 'submit_evidence',
    'holder_did': holderDid,
    'challenge_id': challenge.challengeId,
    'challenge_nonce': challenge.nonce,
    'audience': challenge.audience.toString(),
    'source_kind': challenge.sourceKind,
    'source_digest': challenge.sourceDigest,
    'requested_claim': challenge.requestedClaim.name,
    'purpose': challenge.purpose,
    'consent_version': challenge.consentVersion,
  };
}

abstract interface class MyDataEvidenceProvider {
  Future<MyDataEvidenceReceipt> submitMyDataEvidence({
    required MyDataEvidenceAuthorization authorization,
    required String holderSignature,
    required File original,
  });
}

class MyDataDerivedCredentialRequestResult {
  const MyDataDerivedCredentialRequestResult({
    required this.request,
    required this.sourceGeneration,
    required this.evidenceReceipt,
  });

  final DerivedCredentialRequest request;

  /// Local-only generation binding used to detect an atomic vault replacement.
  /// It is deliberately absent from [DerivedCredentialRequest.toJson].
  final String sourceGeneration;
  final MyDataEvidenceReceipt evidenceReceipt;
}

class MyDataDerivedCredentialRequestService {
  MyDataDerivedCredentialRequestService({
    required this.vault,
    required this.challengeProvider,
    required this.evidenceProvider,
    required this.signer,
    DateTime Function()? now,
  }) : _now = now ?? (() => DateTime.now().toUtc());

  final MyDataVault vault;
  final MyDataDerivedChallengeProvider challengeProvider;
  final MyDataEvidenceProvider evidenceProvider;
  final DidSigner signer;
  final DateTime Function() _now;

  Future<MyDataDerivedCredentialRequestResult> create({
    required String documentId,
    required MinimalDerivedClaim claim,
    required String holderDid,
  }) async {
    final option = MyDataDerivedCredentialPolicy.requireOption(
      documentId,
      claim,
    );
    final initial = await _requireEligibleEntry(documentId);

    final challenge = await challengeProvider.requestMyDataDerivedChallenge(
      holderDid: holderDid,
      sourceKind: documentId,
      sourceDigest: initial.sha256Hex,
      requestedClaim: claim,
      purpose: option.purpose,
      consentVersion: option.consentVersion,
    );
    _validateChallenge(
      challenge,
      holderDid: holderDid,
      sourceKind: documentId,
      sourceDigest: initial.sha256Hex,
      option: option,
    );

    // Re-check after the network boundary so a replaced or changed original
    // can never be attached to a challenge for an older generation.
    final current = await _requireEligibleEntry(documentId);
    if (current.generation != initial.generation ||
        current.sha256Hex != initial.sha256Hex) {
      throw const MyDataDerivedCredentialException(
        'source_changed',
        'The MyData original changed while creating the request.',
      );
    }

    final request = DerivedCredentialRequest.create(
      challengeId: challenge.challengeId,
      nonce: challenge.nonce,
      holderDid: holderDid,
      audience: challenge.audience,
      expiresAt: challenge.expiresAt,
      purpose: option.purpose,
      consentVersion: option.consentVersion,
      claim: claim,
      evidenceKind: DerivedEvidenceKind.myDataDocument,
      sourceKind: documentId,
      sourceDigest: current.sha256Hex,
      now: _now(),
    );
    DerivedCredentialRequest.rejectUnsafePayload(request.toJson());
    final original = await vault.original(documentId);
    if (original == null) {
      throw const MyDataDerivedCredentialException(
        'source_changed',
        'The MyData original changed before evidence submission.',
      );
    }
    final authorization = MyDataEvidenceAuthorization(
      holderDid: holderDid,
      challenge: challenge,
    );
    final signature = await signer.sign(
      utf8.encode(jsonEncode(authorization.toJson())),
    );
    final receipt = await evidenceProvider.submitMyDataEvidence(
      authorization: authorization,
      holderSignature: signature.hex,
      original: original,
    );
    if (receipt.sessionId != challenge.challengeId ||
        receipt.sourceDigest != current.sha256Hex) {
      throw const MyDataDerivedCredentialException(
        'invalid_evidence_receipt',
        'Issuer receipt does not match the approved evidence session.',
      );
    }
    try {
      await vault.markSignatureVerified(
        documentId: documentId,
        generation: current.generation,
        sourceDigest: current.sha256Hex,
        verifiedAt: receipt.verifiedAt,
        certificateSha256: receipt.certificateSha256,
      );
    } on MyDataVaultException {
      throw const MyDataDerivedCredentialException(
        'source_changed',
        'The MyData original changed before verification was saved.',
      );
    }
    return MyDataDerivedCredentialRequestResult(
      request: request,
      sourceGeneration: current.generation,
      evidenceReceipt: receipt,
    );
  }

  Future<MyDataVaultEntry> _requireEligibleEntry(String documentId) async {
    final entry = await vault.readEntry(documentId);
    if (entry == null) {
      throw const MyDataDerivedCredentialException(
        'source_missing',
        'The MyData original is not stored on this device.',
      );
    }
    final integrity = await vault.integrity(documentId);
    if (integrity != MyDataIntegrity.verified) {
      throw const MyDataDerivedCredentialException(
        'source_integrity_failed',
        'The MyData original no longer matches its local fingerprint.',
      );
    }
    if (entry.signatureEnvelope != MyDataSignatureEnvelope.presentUnverified &&
        entry.signatureEnvelope != MyDataSignatureEnvelope.verified) {
      throw const MyDataDerivedCredentialException(
        'source_not_government_verified',
        'The MyData original has no independently verified government signature.',
      );
    }
    return entry;
  }

  void _validateChallenge(
    MyDataDerivedChallenge challenge, {
    required String holderDid,
    required String sourceKind,
    required String sourceDigest,
    required MyDataDerivedClaimOption option,
  }) {
    if (challenge.holderDid != holderDid ||
        challenge.audience != challengeProvider.expectedDerivedAudience ||
        challenge.sourceKind != sourceKind ||
        challenge.sourceDigest != sourceDigest ||
        challenge.requestedClaim != option.claim ||
        challenge.purpose != option.purpose ||
        challenge.consentVersion != option.consentVersion) {
      throw const MyDataDerivedCredentialException(
        'challenge_mismatch',
        'Issuer challenge does not match the approved MyData request.',
      );
    }
  }
}
