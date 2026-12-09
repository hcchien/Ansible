import 'package:ansible_vc/ansible_vc.dart';
import 'package:test/test.dart';

void main() {
  final now = DateTime.utc(2026, 8, 31);

  test('creates a single-purpose, challenge-bound minimal request', () {
    final request = DerivedCredentialRequest.create(
      challengeId: 'challenge-1',
      nonce: '0123456789abcdef',
      holderDid: 'did:plc:holder1234567890',
      audience: Uri.parse('https://issuer.elix.cool'),
      expiresAt: now.add(const Duration(minutes: 5)),
      purpose: 'prove_age_over_18',
      consentVersion: 'derived-age-v1',
      claim: MinimalDerivedClaim.ageOver18,
      evidenceKind: DerivedEvidenceKind.twdiwCredential,
      sourceKind: 'twdiw-person-credential',
      sourceDigest: 'a' * 64,
      now: now,
    );

    expect(request.toJson()['requested_claim'], 'ageOver18');
    expect(request.toJson()['source_kind'], 'twdiw-person-credential');
    expect(request.toJson().containsKey('claim_value'), isFalse);
    expect(request.toJson().containsKey('raw_document'), isFalse);
  });

  test('rejects a purpose that does not match the one requested claim', () {
    expect(
      () => DerivedCredentialRequest.create(
        challengeId: 'challenge-1',
        nonce: '0123456789abcdef',
        holderDid: 'did:plc:holder1234567890',
        audience: Uri.parse('https://issuer.elix.cool'),
        expiresAt: now.add(const Duration(minutes: 5)),
        purpose: 'prove_humanity',
        consentVersion: 'derived-age-v1',
        claim: MinimalDerivedClaim.ageOver18,
        evidenceKind: DerivedEvidenceKind.twdiwCredential,
        sourceKind: 'twdiw-person-credential',
        sourceDigest: 'a' * 64,
        now: now,
      ),
      throwsA(isA<DerivedCredentialRequestException>()),
    );
  });

  test('rejects an unbounded or malformed source kind', () {
    expect(
      () => DerivedCredentialRequest.create(
        challengeId: 'challenge-1',
        nonce: '0123456789abcdef',
        holderDid: 'did:plc:holder1234567890',
        audience: Uri.parse('https://issuer.elix.cool'),
        expiresAt: now.add(const Duration(minutes: 5)),
        purpose: 'prove_age_over_18',
        consentVersion: 'derived-age-v1',
        claim: MinimalDerivedClaim.ageOver18,
        evidenceKind: DerivedEvidenceKind.myDataDocument,
        sourceKind: '../mydata-household',
        sourceDigest: 'a' * 64,
        now: now,
      ),
      throwsA(isA<DerivedCredentialRequestException>()),
    );
  });

  test('rejects raw identity and app-produced booleans recursively', () {
    for (final payload in [
      {
        'evidence': {
          'document': {'national_id': 'A123456789'},
        },
      },
      {
        'evidence': [
          {'claim_value': true},
        ],
      },
      {
        'result': {'verified_by_app': true},
      },
    ]) {
      expect(
        () => DerivedCredentialRequest.rejectUnsafePayload(payload),
        throwsA(
          isA<DerivedCredentialRequestException>().having(
            (error) => error.code,
            'code',
            'prohibited_field',
          ),
        ),
      );
    }
  });

  test(
    'raw MyData remains ineligible without verified government signature',
    () {
      expect(
        myDataCanBackDerivedCredential(
          signatureEnvelopeVerified: false,
          sourceIntegrityVerified: true,
        ),
        isFalse,
      );
      expect(
        myDataCanBackDerivedCredential(
          signatureEnvelopeVerified: true,
          sourceIntegrityVerified: true,
        ),
        isTrue,
      );
    },
  );
}
