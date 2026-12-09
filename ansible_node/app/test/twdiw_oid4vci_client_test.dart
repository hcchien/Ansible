import 'dart:convert';

import 'package:ansible_did/ansible_did.dart';
import 'package:ansible_node/services/credential_payload_codec.dart';
import 'package:ansible_node/services/twdiw_oid4vci_client.dart';
import 'package:ansible_node/services/wallet_holder_key_service.dart';
import 'package:ansible_store/ansible_store.dart';
import 'package:ansible_vc/ansible_vc.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('parses TWDIW offer links by value and by reference', () {
    final reference = TwdiwCredentialOfferLink.parse(
      'openid-credential-offer://?credential_offer_uri='
      'https%3A%2F%2Fdemo.wallet.gov.tw%2Foffer%2F1',
    );
    expect(reference, isA<TwdiwCredentialOfferReference>());

    final inline = TwdiwCredentialOfferLink.parse(
      Uri(
        scheme: 'modadigitalwallet',
        queryParameters: {'credential_offer': jsonEncode(_offer)},
      ).toString(),
    );
    expect(inline, isA<TwdiwCredentialOfferInline>());
  });

  test('refuses an untrusted reference before making a request', () async {
    var requests = 0;
    final client = TwdiwOid4vciClient(
      walletRepository: _FakeWalletRepository(),
      authorizer: _RejectingAuthorizer(),
      httpClient: MockClient((request) async {
        requests++;
        return http.Response('{}', 200);
      }),
    );

    await expectLater(
      client.collect(
        'openid-credential-offer://?credential_offer_uri='
        'https%3A%2F%2Fevil.example%2Foffer',
      ),
      throwsA(isA<TwdiwOid4vciException>()),
    );
    expect(requests, 0);
  });

  test(
    'collects, verifies, and stores one card under a fresh holder key',
    () async {
      final holderKey = _FakeDisposableHolderKey();
      final repository = _FakeWalletRepository();
      final issuerDid = JwkJcsDid.encodeCoordinates(
        x: List<int>.generate(32, (index) => index + 1),
        y: List<int>.generate(32, (index) => 255 - index),
      );
      final serialized = _credential(issuerDid, holderKey.publicKeyBytes);
      final requests = <http.Request>[];
      final client = TwdiwOid4vciClient(
        walletRepository: repository,
        authorizer: _AllowingAuthorizer(issuerDid),
        holderKeyFactory: (_) => holderKey,
        signatureVerifier: _AlwaysValidVerifier(),
        collectionIdFactory: () => 'random-collection-id',
        now: () => DateTime.utc(2026, 8, 31),
        payloadCodec: SecureCredentialPayloadCodec(
          secureStorage: const FlutterSecureStorage(),
        ),
        httpClient: MockClient((request) async {
          requests.add(request);
          if (request.url.path.endsWith(
            '/.well-known/openid-credential-issuer',
          )) {
            return _jsonResponse({
              'credential_endpoint':
                  'https://demo.wallet.gov.tw/api/issuer/000/credential',
              'credential_configurations_supported': {
                'demo_card': {
                  'display': [
                    {'name': '數位駕照'},
                  ],
                },
              },
            });
          }
          if (request.url.path.endsWith('/token')) {
            expect(request.bodyFields['client_id'], 'moda_dw');
            return _jsonResponse({
              'access_token': 'access-token',
              'c_nonce': 'nonce-1',
              'authorization_details': [
                {
                  'credential_identifiers': ['credential-id-1'],
                },
              ],
            });
          }
          expect(request.url.path.endsWith('/credential'), isTrue);
          expect(request.headers['authorization'], 'Bearer access-token');
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['credential_identifier'], 'credential-id-1');
          final proof =
              ((body['proofs'] as Map)['jwt'] as List).single as String;
          final proofPayload = _decodeJwtPart(proof.split('.')[1]);
          expect(
            proofPayload['aud'],
            'https://demo.wallet.gov.tw/api/issuer/000/',
          );
          expect(proofPayload['iss'], 'moda_dw');
          return _jsonResponse({'credential': serialized});
        }),
      );
      final link = Uri(
        scheme: 'openid-credential-offer',
        queryParameters: {'credential_offer': jsonEncode(_offer)},
      ).toString();

      final receipt = await client.collect(link);

      expect(receipt.acceptedClientId, 'moda_dw');
      expect(receipt.status, WalletCredentialStatus.unchecked);
      expect(repository.saved?.displayName, '數位駕照');
      expect(repository.saved?.credentialType, startsWith('TWDIWCredential:'));
      expect(
        repository.encryptedPayload,
        startsWith('secure-storage-json-v1:'),
      );
      expect(holderKey.deleted, isFalse);
      expect(requests, hasLength(3));
    },
  );

  test('deletes the fresh holder key when issuance fails', () async {
    final key = _FakeDisposableHolderKey();
    final issuerDid = JwkJcsDid.encodeCoordinates(
      x: List<int>.filled(32, 1),
      y: List<int>.filled(32, 2),
    );
    final client = TwdiwOid4vciClient(
      walletRepository: _FakeWalletRepository(),
      authorizer: _AllowingAuthorizer(issuerDid),
      holderKeyFactory: (_) => key,
      signatureVerifier: _AlwaysValidVerifier(),
      collectionIdFactory: () => 'failed-collection',
      httpClient: MockClient((request) async {
        if (request.url.path.endsWith(
          '/.well-known/openid-credential-issuer',
        )) {
          return http.Response(
            jsonEncode({
              'credential_endpoint':
                  'https://demo.wallet.gov.tw/api/issuer/000/credential',
              'credential_configurations_supported': {'demo_card': {}},
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/token')) {
          return http.Response(
            jsonEncode({'access_token': 'token', 'c_nonce': 'nonce'}),
            200,
          );
        }
        return http.Response('{}', 200);
      }),
    );
    final link = Uri(
      scheme: 'openid-credential-offer',
      queryParameters: {'credential_offer': jsonEncode(_offer)},
    ).toString();

    await expectLater(
      client.collect(link),
      throwsA(isA<TwdiwOid4vciException>()),
    );
    expect(key.deleted, isTrue);
  });
}

const _offer = {
  'credential_issuer': 'https://demo.wallet.gov.tw/api/issuer/000',
  'credential_configuration_ids': ['demo_card'],
  'grants': {
    'urn:ietf:params:oauth:grant-type:pre-authorized_code': {
      'pre-authorized_code': 'pre-authorized-code',
    },
  },
};

class _AllowingAuthorizer implements TwdiwIssuerAuthorizer {
  const _AllowingAuthorizer(this.issuerDid);
  final String issuerDid;

  @override
  Future<TwdiwIssuerAuthorization> authorize(Uri candidate) async {
    if (candidate.host != 'demo.wallet.gov.tw') {
      throw const TwdiwOid4vciException(
        'untrusted_issuer',
        'Untrusted issuer.',
      );
    }
    return TwdiwIssuerAuthorization(
      organizationId: '000',
      issuerDid: issuerDid,
      canonicalOrigin: Uri.parse('https://demo.wallet.gov.tw'),
      registryVerified: true,
    );
  }
}

class _RejectingAuthorizer implements TwdiwIssuerAuthorizer {
  @override
  Future<TwdiwIssuerAuthorization> authorize(Uri candidate) async {
    throw const TwdiwOid4vciException('untrusted_issuer', 'Untrusted issuer.');
  }
}

class _AlwaysValidVerifier implements P256CredentialSignatureVerifier {
  @override
  Future<bool> verify({
    required List<int> publicKeyX963,
    required List<int> message,
    required List<int> derSignature,
  }) async => true;
}

class _FakeDisposableHolderKey implements DisposableHolderBindingKey {
  bool deleted = false;
  final publicKeyBytes = <int>[
    0x04,
    ...List<int>.generate(32, (index) => index + 20),
    ...List<int>.generate(32, (index) => 180 - index),
  ];

  @override
  Future<IdentityPublicKey> ensureKey() async => IdentityPublicKey(
    algorithm: IdentityKeyAlgorithm.p256Sha256,
    publicKeyHex: _hex(publicKeyBytes),
    custody: IdentityKeyCustody.hardware,
  );

  @override
  Future<IdentitySignature> sign(
    List<int> message, {
    bool reuseAuthenticationContext = false,
  }) async => IdentitySignature(
    algorithm: IdentityKeyAlgorithm.p256Sha256,
    hex: _hex([
      0x30,
      0x44,
      0x02,
      0x20,
      ...List<int>.filled(32, 1),
      0x02,
      0x20,
      ...List<int>.filled(32, 2),
    ]),
  );

  @override
  Future<void> delete() async => deleted = true;
}

class _FakeWalletRepository implements WalletRepository {
  WalletCredential? saved;
  String? encryptedPayload;

  @override
  Future<void> saveCredential({
    required WalletCredential metadata,
    required String encryptedPayload,
    required String encryptionVersion,
  }) async {
    saved = metadata;
    this.encryptedPayload = encryptedPayload;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

String _credential(String issuerDid, List<int> holderKey) {
  final holderDid = JwkJcsDid.encodeX963(holderKey);
  final disclosure = _base64Json(['salt', 'name', '陳筱玲']);
  final commitment = _base64(sha256.convert(utf8.encode(disclosure)).bytes);
  final header = _base64Json({'alg': 'ES256', 'typ': 'vc+sd-jwt'});
  final payload = _base64Json({
    'iss': issuerDid,
    'sub': holderDid,
    'nbf': DateTime.utc(2026).millisecondsSinceEpoch ~/ 1000,
    'exp': DateTime.utc(2027).millisecondsSinceEpoch ~/ 1000,
    'cnf': {
      'jwk': {
        'crv': 'P-256',
        'kty': 'EC',
        'x': _base64(holderKey.sublist(1, 33)),
        'y': _base64(holderKey.sublist(33, 65)),
      },
    },
    'vc': {
      'type': ['VerifiableCredential', 'demo_card'],
      'credentialSubject': {
        '_sd_alg': 'sha-256',
        '_sd': [commitment],
      },
    },
  });
  return '$header.$payload.${_base64(List<int>.filled(64, 3))}~$disclosure~';
}

Map<String, dynamic> _decodeJwtPart(String value) =>
    jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(value))))
        as Map<String, dynamic>;

String _base64Json(Object? value) => _base64(utf8.encode(jsonEncode(value)));
String _base64(List<int> value) => base64Url.encode(value).replaceAll('=', '');
String _hex(List<int> value) =>
    value.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

http.Response _jsonResponse(Object? value, {int statusCode = 200}) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(value)),
      statusCode,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );
