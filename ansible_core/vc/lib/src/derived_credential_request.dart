class DerivedCredentialRequestException implements Exception {
  const DerivedCredentialRequestException(this.code, this.message);
  final String code;
  final String message;

  @override
  String toString() => 'DerivedCredentialRequestException($code): $message';
}

enum MinimalDerivedClaim {
  humanVerified,
  nationalityVerified,
  citizenshipVerified,
  ageOver18,
}

enum DerivedEvidenceKind {
  twdiwCredential,
  passportNfc,
  mobileMoica,
  myDataDocument,
}

/// Metadata for requesting exactly one minimal Elix credential.
///
/// Original evidence is intentionally absent. It must travel over the Issuer's
/// bounded evidence session and be verified there; an app-produced boolean is
/// never evidence that a government made the claim.
class DerivedCredentialRequest {
  const DerivedCredentialRequest._({
    required this.challengeId,
    required this.nonce,
    required this.holderDid,
    required this.audience,
    required this.expiresAt,
    required this.purpose,
    required this.consentVersion,
    required this.claim,
    required this.evidenceKind,
    required this.sourceKind,
    required this.sourceDigest,
  });

  static const allowedPurposes = <String>{
    'prove_humanity',
    'prove_nationality',
    'prove_citizenship',
    'prove_age_over_18',
  };

  final String challengeId;
  final String nonce;
  final String holderDid;
  final Uri audience;
  final DateTime expiresAt;
  final String purpose;
  final String consentVersion;
  final MinimalDerivedClaim claim;
  final DerivedEvidenceKind evidenceKind;
  final String sourceKind;
  final String sourceDigest;

  factory DerivedCredentialRequest.create({
    required String challengeId,
    required String nonce,
    required String holderDid,
    required Uri audience,
    required DateTime expiresAt,
    required String purpose,
    required String consentVersion,
    required MinimalDerivedClaim claim,
    required DerivedEvidenceKind evidenceKind,
    required String sourceKind,
    required String sourceDigest,
    DateTime? now,
  }) {
    final currentTime = (now ?? DateTime.now()).toUtc();
    final expiry = expiresAt.toUtc();
    final expectedPurpose = switch (claim) {
      MinimalDerivedClaim.humanVerified => 'prove_humanity',
      MinimalDerivedClaim.nationalityVerified => 'prove_nationality',
      MinimalDerivedClaim.citizenshipVerified => 'prove_citizenship',
      MinimalDerivedClaim.ageOver18 => 'prove_age_over_18',
    };
    if (challengeId.trim().isEmpty ||
        nonce.length < 16 ||
        holderDid.trim().isEmpty ||
        audience.scheme != 'https' ||
        audience.host.isEmpty ||
        audience.userInfo.isNotEmpty ||
        purpose != expectedPurpose ||
        !allowedPurposes.contains(purpose) ||
        consentVersion.trim().isEmpty ||
        !_sourceKind.hasMatch(sourceKind) ||
        !_sha256Hex.hasMatch(sourceDigest) ||
        !expiry.isAfter(currentTime) ||
        expiry.isAfter(currentTime.add(const Duration(minutes: 10)))) {
      throw const DerivedCredentialRequestException(
        'invalid_request',
        'Derived-credential request is incomplete or outside its bounded session.',
      );
    }
    return DerivedCredentialRequest._(
      challengeId: challengeId,
      nonce: nonce,
      holderDid: holderDid,
      audience: audience,
      expiresAt: expiry,
      purpose: purpose,
      consentVersion: consentVersion,
      claim: claim,
      evidenceKind: evidenceKind,
      sourceKind: sourceKind,
      sourceDigest: sourceDigest,
    );
  }

  Map<String, Object?> toJson() => {
    'challenge_id': challengeId,
    'nonce': nonce,
    'holder_did': holderDid,
    'audience': audience.toString(),
    'expires_at': expiresAt.toIso8601String(),
    'purpose': purpose,
    'consent_version': consentVersion,
    'requested_claim': claim.name,
    'evidence_kind': evidenceKind.name,
    'source_kind': sourceKind,
    'source_digest': sourceDigest,
  };

  /// Recursively rejects raw identity and app-asserted result fields before a
  /// request crosses the Issuer boundary.
  static void rejectUnsafePayload(Object? payload) {
    final prohibited = _findProhibited(payload);
    if (prohibited != null) {
      throw DerivedCredentialRequestException(
        'prohibited_field',
        'Derived-credential request contains prohibited field "$prohibited".',
      );
    }
  }

  static String? _findProhibited(Object? value) {
    if (value is Map) {
      for (final entry in value.entries) {
        final key = entry.key.toString();
        if (_prohibitedFields.contains(key)) return key;
        final nested = _findProhibited(entry.value);
        if (nested != null) return nested;
      }
    } else if (value is Iterable) {
      for (final item in value) {
        final nested = _findProhibited(item);
        if (nested != null) return nested;
      }
    }
    return null;
  }
}

final _sha256Hex = RegExp(r'^[0-9a-f]{64}$');
final _sourceKind = RegExp(r'^[a-z0-9]+(?:-[a-z0-9]+)*$');

const _prohibitedFields = <String>{
  'nationalId',
  'national_id',
  'legalName',
  'legal_name',
  'birthDate',
  'birth_date',
  'address',
  'householdRegistrationAddress',
  'certificateSerialNumber',
  'documentNumber',
  'passportNumber',
  'rawProviderAssertion',
  'raw_document',
  'rawDocument',
  'claimValue',
  'claim_value',
  'isVerified',
  'verified_by_app',
};

/// Fail-closed eligibility for the raw MyData source class.
///
/// A local file hash proves only that the file did not change after import. It
/// does not prove who created it. Production issuance may proceed only when an
/// independently verifiable government signature envelope has been verified.
bool myDataCanBackDerivedCredential({
  required bool signatureEnvelopeVerified,
  required bool sourceIntegrityVerified,
}) => signatureEnvelopeVerified && sourceIntegrityVerified;
