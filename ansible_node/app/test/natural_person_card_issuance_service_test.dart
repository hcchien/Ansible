import 'dart:convert';

import 'package:ansible_did/ansible_did.dart';
import 'package:ansible_node/services/natural_person_card_issuance_service.dart';
import 'package:ansible_node/services/vc_issuer_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _did = 'did:plc:abcdefghijklmnop';
const _vk =
    'sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _root =
    'sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('direct TP07 flow sends only challenge-bound proof material', () async {
    final requests = <http.Request>[];
    final client = VcIssuerClient(
      baseUrl: 'https://issuer.elix.cool',
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path.endsWith('/challenges')) {
          expect(jsonDecode(request.body), {'did': _did});
          return http.Response(
            jsonEncode({
              'challenge_id': 'challenge-1',
              'nonce': 'nonce-1',
              'did': _did,
              'issuer': 'https://issuer.elix.cool',
              'scope': naturalPersonCardScope,
              'circuit_manifest_version': 'tp07_personhood_v1',
              'verification_key_hash': _vk,
              'revocation_root': _root,
              'expires_at': '2099-01-01T00:00:00Z',
            }),
            201,
          );
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body.keys.toSet(), {
          'did',
          'challenge_id',
          'challenge_nonce',
          'zkp_proof',
          'zkp_circuit_version',
          'verification_key_hash',
          'revocation_root',
          'holder_signature',
        });
        expect(body['zkp_proof'], {
          'proof': 'opaque-proof',
          'publicInputs': ['challenge-bound'],
        });
        for (final prohibited in const [
          'national_id',
          'legal_name',
          'certificate',
          'card_signature',
          'pin',
          'apdu',
        ]) {
          expect(body.containsKey(prohibited), isFalse);
        }
        expect(body['holder_signature'], 'holder-signature');
        return http.Response(
          jsonEncode({
            'vc': {
              'id': 'https://issuer.elix.cool/vc/card-1',
              'credentialSubject': {
                'id': _did,
                'humanVerified': true,
                'assuranceMethod': 'natural_person_card_nfc_zkp',
                'disclosureModel': 'zero_knowledge',
              },
            },
          }),
          200,
        );
      }),
    );
    final signer = _RecordingSigner();
    final service = NaturalPersonCardIssuanceService(
      issuerClient: client,
      localProver: _LocalProver(),
      holderSigner: signer,
    );

    final credential = await service.issue(holderDid: _did);

    expect(credential['id'], 'https://issuer.elix.cool/vc/card-1');
    expect(requests, hasLength(2));
    final authorization = utf8.decode(signer.message!);
    expect(authorization, isNot(contains('opaque-proof')));
    expect(authorization, isNot(contains('national_id')));
    expect(authorization, contains('zkp_proof_sha256'));
  });

  test('native boundary receives no cardholder identity fields', () async {
    const channel = MethodChannel('elix/natural_person_card_zkp_test');
    MethodCall? seen;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          seen = call;
          return {
            'proof_envelope': {'proof': 'opaque'},
            'circuit_version': 'tp07_personhood_v1',
            'verification_key_hash': _vk,
            'revocation_root': _root,
          };
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    final prover = MethodChannelNaturalPersonCardLocalProver(channel: channel);
    await prover.createProof(_challenge());

    expect(seen?.method, 'createProof');
    final arguments = Map<String, Object?>.from(seen?.arguments as Map);
    expect(arguments.keys.toSet(), {
      'challenge_id',
      'challenge_nonce',
      'did',
      'issuer',
      'scope',
      'circuit_version',
      'verification_key_hash',
      'revocation_root',
    });
    expect(arguments.keys, isNot(contains('national_id')));
    expect(arguments.keys, isNot(contains('certificate')));
  });

  test('native boundary rejects raw witness material in its result', () async {
    const channel = MethodChannel('elix/natural_person_card_zkp_raw_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async {
          return {
            'proof_envelope': {
              'proof': 'opaque',
              'private': {'national_id': 'Z123000000'},
            },
            'circuit_version': 'tp07_personhood_v1',
            'verification_key_hash': _vk,
            'revocation_root': _root,
          };
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    await expectLater(
      MethodChannelNaturalPersonCardLocalProver(
        channel: channel,
      ).createProof(_challenge()),
      throwsFormatException,
    );
  });

  test('unavailable native prover fails before contacting Issuer', () async {
    var contacted = false;
    final service = NaturalPersonCardIssuanceService(
      issuerClient: VcIssuerClient(
        baseUrl: 'https://issuer.elix.cool',
        client: MockClient((_) async {
          contacted = true;
          return http.Response('{}', 500);
        }),
      ),
      localProver: _UnavailableProver(),
      holderSigner: _RecordingSigner(),
    );

    await expectLater(service.issue(holderDid: _did), throwsStateError);
    expect(contacted, isFalse);
  });
}

NaturalPersonCardIssuanceChallenge _challenge() =>
    NaturalPersonCardIssuanceChallenge(
      challengeId: 'challenge-1',
      nonce: 'nonce-1',
      did: _did,
      issuer: Uri.parse('https://issuer.elix.cool'),
      scope: naturalPersonCardScope,
      circuitManifestVersion: 'tp07_personhood_v1',
      verificationKeyHash: _vk,
      revocationRoot: _root,
      expiresAt: DateTime.utc(2099),
    );

class _LocalProver implements NaturalPersonCardLocalProver {
  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<NaturalPersonCardLocalProof> createProof(
    NaturalPersonCardIssuanceChallenge challenge,
  ) async => NaturalPersonCardLocalProof(
    proofEnvelope: const {
      'proof': 'opaque-proof',
      'publicInputs': ['challenge-bound'],
    },
    circuitVersion: challenge.circuitManifestVersion,
    verificationKeyHash: challenge.verificationKeyHash,
    revocationRoot: challenge.revocationRoot,
  );
}

class _RecordingSigner implements DidSigner {
  List<int>? message;

  @override
  Future<Ed25519Signature> sign(List<int> message) async {
    this.message = List<int>.from(message);
    return const Ed25519Signature('holder-signature');
  }
}

class _UnavailableProver implements NaturalPersonCardLocalProver {
  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<NaturalPersonCardLocalProof> createProof(
    NaturalPersonCardIssuanceChallenge challenge,
  ) => throw StateError('must not be called');
}
