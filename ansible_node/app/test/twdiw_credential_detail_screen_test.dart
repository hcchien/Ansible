import 'dart:convert';

import 'package:ansible_did/ansible_did.dart';
import 'package:ansible_node/screens/twdiw_credential_detail_screen.dart';
import 'package:ansible_node/services/credential_payload_codec.dart';
import 'package:ansible_node/services/user_presence_verifier.dart';
import 'package:ansible_store/ansible_store.dart';
import 'package:ansible_vc/ansible_vc.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets(
    'keeps TWDIW personal claims masked until device authentication',
    (tester) async {
      final compact = _credential();
      final codec = SecureCredentialPayloadCodec(
        secureStorage: const FlutterSecureStorage(),
      );
      final sealed = await codec.seal(
        credentialId: 'twdiw-local-id',
        payloadJson: jsonEncode({
          'format': 'twdiw_vcdm_sd_jwt_v1',
          'compact': compact,
        }),
      );
      final repository = _Repository(sealed.encodedPayload);

      await tester.pumpWidget(
        MaterialApp(
          home: TwdiwCredentialDetailScreen(
            credential: _metadata,
            repository: repository,
            payloadCodec: codec,
            reader: TwdiwCredentialReader(verifier: _Verifier()),
            userPresenceVerifier: _PresenceVerifier(true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('name'), findsOneWidget);
      expect(find.text('陳筱玲'), findsNothing);
      expect(find.text('••••••••'), findsOneWidget);

      await tester.tap(find.byKey(const Key('twdiw_reveal_claims')));
      await tester.pumpAndSettle();

      expect(find.text('陳筱玲'), findsOneWidget);
      expect(find.text('••••••••'), findsNothing);
    },
  );
}

final _metadata = WalletCredential(
  credentialId: 'twdiw-local-id',
  issuerDid: 'did:key:issuer',
  holderDid: 'did:key:holder',
  credentialType: 'TWDIWCredential:demo_card',
  status: WalletCredentialStatus.unchecked,
  validFrom: DateTime.utc(2026),
  validUntil: DateTime.utc(2027),
  displayName: '數位駕照',
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

class _Repository implements WalletRepository {
  _Repository(this.payload);
  final String payload;

  @override
  Future<String?> getEncryptedPayload(String credentialId) async => payload;

  @override
  Future<List<WalletPresentation>> listPresentations(
    String credentialId,
  ) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Verifier implements P256CredentialSignatureVerifier {
  @override
  Future<bool> verify({
    required List<int> publicKeyX963,
    required List<int> message,
    required List<int> derSignature,
  }) async => true;
}

class _PresenceVerifier implements UserPresenceVerifier {
  const _PresenceVerifier(this.accepted);
  final bool accepted;

  @override
  Future<bool> verify({required String reason}) async => accepted;
}

String _credential() {
  final issuerX = List<int>.generate(32, (index) => index + 1);
  final issuerY = List<int>.generate(32, (index) => 255 - index);
  final holderX = List<int>.generate(32, (index) => index + 40);
  final holderY = List<int>.generate(32, (index) => 170 - index);
  final issuer = JwkJcsDid.encodeCoordinates(x: issuerX, y: issuerY);
  final holder = JwkJcsDid.encodeCoordinates(x: holderX, y: holderY);
  final disclosure = _b64Json(['salt', 'name', '陳筱玲']);
  final digest = _b64(sha256.convert(utf8.encode(disclosure)).bytes);
  final header = _b64Json({'alg': 'ES256', 'typ': 'vc+sd-jwt'});
  final payload = _b64Json({
    'iss': issuer,
    'sub': holder,
    'nbf': DateTime.utc(2026).millisecondsSinceEpoch ~/ 1000,
    'exp': DateTime.utc(2027).millisecondsSinceEpoch ~/ 1000,
    'cnf': {
      'jwk': {
        'crv': 'P-256',
        'kty': 'EC',
        'x': _b64(holderX),
        'y': _b64(holderY),
      },
    },
    'vc': {
      'type': ['VerifiableCredential', 'demo_card'],
      'credentialSubject': {
        '_sd_alg': 'sha-256',
        '_sd': [digest],
      },
    },
  });
  return '$header.$payload.${_b64(List<int>.filled(64, 1))}~$disclosure~';
}

String _b64Json(Object? value) => _b64(utf8.encode(jsonEncode(value)));
String _b64(List<int> value) => base64Url.encode(value).replaceAll('=', '');
