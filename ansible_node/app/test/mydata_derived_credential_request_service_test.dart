import 'dart:convert';
import 'dart:io';

import 'package:ansible_did/ansible_did.dart';
import 'package:ansible_node/services/mydata_derived_credential_request_service.dart';
import 'package:ansible_node/services/mydata_vault.dart';
import 'package:ansible_vc/ansible_vc.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 8, 31, 12);
  const holderDid = 'did:plc:holder1234567890';
  late Directory root;
  late MyDataVault vault;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('elix-mydata-derived-');
    vault = await MyDataVault.open(
      directory: Directory('${root.path}/vault'),
      now: () => now,
    );
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<MyDataVaultEntry> importHousehold({
    bool completeEnvelope = true,
    String marker = 'original',
  }) async {
    final source = File('${root.path}/$marker.zip')
      ..writeAsBytesSync(
        _zip(
          completeEnvelope
              ? {
                  'META-INFO/manifest.xml': utf8.encode('<manifest/>'),
                  'META-INFO/manifest.sha256withrsa': [1, 2, 3],
                  'META-INFO/certificate.cer': utf8.encode('certificate'),
                  'record.json': utf8.encode('{"marker":"$marker"}'),
                }
              : {'record.json': utf8.encode('{"marker":"$marker"}')},
        ),
      );
    return vault.importOriginal(documentId: 'mydata-household', source: source);
  }

  test(
    'builds one challenge-bound request from an unchanged original',
    () async {
      final entry = await importHousehold();
      final provider = _ChallengeProvider(now: now);
      final service = MyDataDerivedCredentialRequestService(
        vault: vault,
        challengeProvider: provider,
        evidenceProvider: provider,
        signer: _Signer(),
        now: () => now,
      );

      final result = await service.create(
        documentId: 'mydata-household',
        claim: MinimalDerivedClaim.ageOver18,
        holderDid: holderDid,
      );

      expect(provider.calls, 1);
      expect(provider.evidenceCalls, 1);
      expect(result.sourceGeneration, entry.generation);
      expect(result.request.sourceDigest, entry.sha256Hex);
      expect(result.request.sourceKind, 'mydata-household');
      expect(result.request.claim, MinimalDerivedClaim.ageOver18);
      expect(result.request.evidenceKind, DerivedEvidenceKind.myDataDocument);
      expect(result.request.toJson().keys.toSet(), {
        'challenge_id',
        'nonce',
        'holder_did',
        'audience',
        'expires_at',
        'purpose',
        'consent_version',
        'requested_claim',
        'evidence_kind',
        'source_kind',
        'source_digest',
      });
      expect(jsonEncode(result.request.toJson()), isNot(contains('original')));
      expect(jsonEncode(result.request.toJson()), isNot(contains('birth')));
      expect(result.evidenceReceipt.status, 'verified');
      expect(
        (await vault.readEntry('mydata-household'))?.signatureEnvelope,
        MyDataSignatureEnvelope.verified,
      );
    },
  );

  test(
    'does not contact Issuer when government signature is unverified',
    () async {
      await importHousehold(completeEnvelope: false);
      final provider = _ChallengeProvider(now: now);

      await expectLater(
        MyDataDerivedCredentialRequestService(
          vault: vault,
          challengeProvider: provider,
          evidenceProvider: provider,
          signer: _Signer(),
          now: () => now,
        ).create(
          documentId: 'mydata-household',
          claim: MinimalDerivedClaim.ageOver18,
          holderDid: holderDid,
        ),
        throwsA(
          isA<MyDataDerivedCredentialException>().having(
            (error) => error.code,
            'code',
            'source_not_government_verified',
          ),
        ),
      );
      expect(provider.calls, 0);
    },
  );

  test('rejects a challenge changed by the Issuer', () async {
    await importHousehold();
    final provider = _ChallengeProvider(
      now: now,
      mutate: (challenge) => MyDataDerivedChallenge(
        challengeId: challenge.challengeId,
        nonce: challenge.nonce,
        holderDid: challenge.holderDid,
        audience: challenge.audience,
        expiresAt: challenge.expiresAt,
        sourceKind: challenge.sourceKind,
        sourceDigest: challenge.sourceDigest,
        requestedClaim: MinimalDerivedClaim.nationalityVerified,
        purpose: 'prove_nationality',
        consentVersion: challenge.consentVersion,
      ),
    );

    await expectLater(
      MyDataDerivedCredentialRequestService(
        vault: vault,
        challengeProvider: provider,
        evidenceProvider: provider,
        signer: _Signer(),
        now: () => now,
      ).create(
        documentId: 'mydata-household',
        claim: MinimalDerivedClaim.ageOver18,
        holderDid: holderDid,
      ),
      throwsA(
        isA<MyDataDerivedCredentialException>().having(
          (error) => error.code,
          'code',
          'challenge_mismatch',
        ),
      ),
    );
  });

  test('rejects a challenge naming a different Issuer audience', () async {
    await importHousehold();
    final provider = _ChallengeProvider(
      now: now,
      mutate: (challenge) => MyDataDerivedChallenge(
        challengeId: challenge.challengeId,
        nonce: challenge.nonce,
        holderDid: challenge.holderDid,
        audience: Uri.parse('https://issuer-attacker.example'),
        expiresAt: challenge.expiresAt,
        sourceKind: challenge.sourceKind,
        sourceDigest: challenge.sourceDigest,
        requestedClaim: challenge.requestedClaim,
        purpose: challenge.purpose,
        consentVersion: challenge.consentVersion,
      ),
    );

    await expectLater(
      MyDataDerivedCredentialRequestService(
        vault: vault,
        challengeProvider: provider,
        evidenceProvider: provider,
        signer: _Signer(),
        now: () => now,
      ).create(
        documentId: 'mydata-household',
        claim: MinimalDerivedClaim.ageOver18,
        holderDid: holderDid,
      ),
      throwsA(
        isA<MyDataDerivedCredentialException>().having(
          (error) => error.code,
          'code',
          'challenge_mismatch',
        ),
      ),
    );
  });

  test(
    'rejects an atomic replacement during the challenge round trip',
    () async {
      await importHousehold();
      final provider = _ChallengeProvider(
        now: now,
        beforeReturn: () async => importHousehold(marker: 'replacement'),
      );

      await expectLater(
        MyDataDerivedCredentialRequestService(
          vault: vault,
          challengeProvider: provider,
          evidenceProvider: provider,
          signer: _Signer(),
          now: () => now,
        ).create(
          documentId: 'mydata-household',
          claim: MinimalDerivedClaim.ageOver18,
          holderDid: holderDid,
        ),
        throwsA(
          isA<MyDataDerivedCredentialException>().having(
            (error) => error.code,
            'code',
            'source_changed',
          ),
        ),
      );
    },
  );

  test('other document kinds have no derived-claim policy', () {
    expect(MyDataDerivedCredentialPolicy.optionsFor('mydata-income'), isEmpty);
    expect(
      MyDataDerivedCredentialPolicy.optionsFor(
        'mydata-household',
      ).map((option) => option.claim),
      [MinimalDerivedClaim.ageOver18, MinimalDerivedClaim.nationalityVerified],
    );
  });
}

typedef _ChallengeMutator =
    MyDataDerivedChallenge Function(MyDataDerivedChallenge challenge);

class _ChallengeProvider
    implements MyDataDerivedChallengeProvider, MyDataEvidenceProvider {
  _ChallengeProvider({required this.now, this.mutate, this.beforeReturn});

  final DateTime now;
  final _ChallengeMutator? mutate;
  final Future<void> Function()? beforeReturn;
  int calls = 0;
  int evidenceCalls = 0;

  @override
  Uri get expectedDerivedAudience => Uri.parse('https://issuer.elix.cool');

  @override
  Future<MyDataDerivedChallenge> requestMyDataDerivedChallenge({
    required String holderDid,
    required String sourceKind,
    required String sourceDigest,
    required MinimalDerivedClaim requestedClaim,
    required String purpose,
    required String consentVersion,
  }) async {
    calls++;
    final challenge = MyDataDerivedChallenge(
      challengeId: 'challenge-1',
      nonce: '0123456789abcdef0123456789abcdef',
      holderDid: holderDid,
      audience: Uri.parse('https://issuer.elix.cool'),
      expiresAt: now.add(const Duration(minutes: 5)),
      sourceKind: sourceKind,
      sourceDigest: sourceDigest,
      requestedClaim: requestedClaim,
      purpose: purpose,
      consentVersion: consentVersion,
    );
    await beforeReturn?.call();
    return mutate?.call(challenge) ?? challenge;
  }

  @override
  Future<MyDataEvidenceReceipt> submitMyDataEvidence({
    required MyDataEvidenceAuthorization authorization,
    required String holderSignature,
    required File original,
  }) async {
    evidenceCalls++;
    expect(holderSignature, 'holder-signature');
    expect(await original.length(), greaterThan(0));
    return MyDataEvidenceReceipt(
      sessionId: authorization.challenge.challengeId,
      status: 'verified',
      sourceDigest: authorization.challenge.sourceDigest,
      verifiedAt: now,
      certificateSha256: List.filled(64, 'b').join(),
      dataFileCount: 1,
    );
  }
}

class _Signer implements DidSigner {
  @override
  Future<Ed25519Signature> sign(List<int> message) async {
    final payload = jsonDecode(utf8.decode(message)) as Map<String, dynamic>;
    expect(payload.keys.toList(), [
      'protocol',
      'action',
      'holder_did',
      'challenge_id',
      'challenge_nonce',
      'audience',
      'source_kind',
      'source_digest',
      'requested_claim',
      'purpose',
      'consent_version',
    ]);
    expect(payload['protocol'], 'elix-derived-evidence-v1');
    expect(payload['action'], 'submit_evidence');
    expect(payload.containsKey('birth_date'), isFalse);
    return const Ed25519Signature('holder-signature');
  }
}

List<int> _zip(Map<String, List<int>> entries) {
  final local = <int>[];
  final central = <int>[];
  var offset = 0;
  for (final item in entries.entries) {
    final name = utf8.encode(item.key);
    final data = item.value;
    final localHeader = <int>[
      ..._u32(0x04034b50),
      ..._u16(20),
      ..._u16(0x800),
      ..._u16(0),
      ..._u16(0),
      ..._u16(0),
      ..._u32(0),
      ..._u32(data.length),
      ..._u32(data.length),
      ..._u16(name.length),
      ..._u16(0),
      ...name,
      ...data,
    ];
    central.addAll([
      ..._u32(0x02014b50),
      ..._u16(20),
      ..._u16(20),
      ..._u16(0x800),
      ..._u16(0),
      ..._u16(0),
      ..._u16(0),
      ..._u32(0),
      ..._u32(data.length),
      ..._u32(data.length),
      ..._u16(name.length),
      ..._u16(0),
      ..._u16(0),
      ..._u16(0),
      ..._u16(0),
      ..._u32(0),
      ..._u32(offset),
      ...name,
    ]);
    local.addAll(localHeader);
    offset += localHeader.length;
  }
  return [
    ...local,
    ...central,
    ..._u32(0x06054b50),
    ..._u16(0),
    ..._u16(0),
    ..._u16(entries.length),
    ..._u16(entries.length),
    ..._u32(central.length),
    ..._u32(local.length),
    ..._u16(0),
  ];
}

List<int> _u16(int value) => [value & 0xff, value >> 8 & 0xff];
List<int> _u32(int value) => [
  value & 0xff,
  value >> 8 & 0xff,
  value >> 16 & 0xff,
  value >> 24 & 0xff,
];
