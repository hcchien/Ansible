import 'dart:convert';

import 'package:ansible_node/services/demo_relay_session.dart';
import 'package:ansible_store/ansible_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Sample sessions only contact staging and verify posts with the registered key', () async {
    const demo = MethodChannel('elix/demo_identity');
    const verification = MethodChannel('elix/hardware_identity_key');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final key = '04${'78' * 64}';
    late String signedPayload;
    final closed = <String>[];
    messenger.setMockMethodCallHandler(demo, (call) async {
      switch (call.method) {
        case 'open':
          return key;
        case 'sign':
          signedPayload = utf8.decode(call.arguments['message'] as Uint8List);
          return 'test-signature';
        case 'close':
          closed.add(call.arguments['session'] as String);
          return null;
        default:
          fail(call.method);
      }
    });
    messenger.setMockMethodCallHandler(verification, (call) async {
      expect(call.method, 'verify');
      expect(call.arguments['public_key_hex'], key);
      expect(call.arguments['signature_hex'], 'test-signature');
      return utf8.decode(call.arguments['message'] as Uint8List) ==
          signedPayload;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(demo, null);
      messenger.setMockMethodCallHandler(verification, null);
    });

    final dids = <String>{};
    for (var i = 0; i < 2; i++) {
      late String did;
      late String handle;
      var badKey = true;
      var anchorCount = 0;
      final session = DemoRelaySession(
        client: MockClient((request) async {
          expect(request.url.origin, 'https://relay-dev.elix.cool');
          final path = request.url.path;
          if (path.endsWith('/register')) {
            final body = jsonDecode(request.body) as Map;
            did = body['did'] as String;
            handle = '${body['handle_suffix']}.test.elix.cool';
            expect(body['signing_algorithm'], 'p256-sha256');
            return http.Response(
              jsonEncode({
                'nonce': 'challenge',
                'expires_at': 'later',
                'handle': handle,
              }),
              200,
            );
          }
          if (path.endsWith('/anchor')) {
            anchorCount++;
            final body = jsonDecode(request.body) as Map;
            expect(
              signedPayload,
              didElixV1RegistrationPayload(
                nonce: 'challenge',
                did: did,
                genesisCommitment: Map<String, Object?>.from(
                  body['genesis_commitment'] as Map,
                ),
              ),
            );
            expect(body['registration_sig'], 'test-signature');
            return http.Response(
              jsonEncode({'did': did, 'handle': handle, 'expires_at': 'later'}),
              200,
            );
          }
          if (path.contains('/public-key/')) {
            return http.Response(
              jsonEncode({
                'did': did,
                'public_key_hex': badKey ? 'wrong' : key,
                'signing_algorithm': 'p256-sha256',
              }),
              200,
            );
          }
          expect(path, contains('/identity/handle/'));
          return http.Response(jsonEncode({'did': did, 'handle': handle}), 200);
        }),
      );
      await expectLater(session.connect(), throwsFormatException);
      await expectLater(session.verifyPost('t', 'b'), throwsStateError);
      badKey = false;
      expect((await session.connect()).did, did);
      expect(anchorCount, 1);
      await session.verifyPost('Garden', 'Basil');
      expect(jsonDecode(signedPayload)['author_did'], did);
      expect(jsonDecode(jsonDecode(signedPayload)['payload']), {
        'title': 'Garden',
        'body': 'Basil',
      });
      dids.add(did);
      session.dispose();
      await expectLater(session.connect(), throwsStateError);
    }
    expect(dids, hasLength(2));
    expect(closed.toSet(), hasLength(2));
  });
}
