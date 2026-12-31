import 'dart:io';

import 'package:ansible_node/services/client_integrity_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(NativeClientIntegrityAdapter.channelName);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  const challenge = ClientIntegrityChallenge(
    challengeId: 'ic_test',
    nonce: 'abcdefghijklmnopqrstuvwxyz0123456789ABCDEFG',
    platform: 'android_play_integrity',
    action: 'auth_login',
  );

  NativeClientIntegrityAdapter android() =>
      NativeClientIntegrityAdapter(platformOverride: 'android_play_integrity');

  test('android adapter forwards the challenge nonce unchanged', () async {
    MethodCall? seen;
    messenger.setMockMethodCallHandler(channel, (call) async {
      seen = call;
      return {
        'platform': 'android_play_integrity',
        'integrity_token': 'token-value',
      };
    });
    final proof = await android().attest(challenge: challenge);
    expect(seen?.method, 'requestIntegrityToken');
    expect((seen?.arguments as Map)['nonce'], challenge.nonce);
    expect(proof.integrityToken, 'token-value');
    expect(proof.challengeId, 'ic_test');
  });

  test('android native Play Integrity errors keep their reason code', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(
        code: 'play_integrity_play_services_not_found',
        message: 'Google Play services are not installed on this device.',
      );
    });
    await expectLater(
      android().attest(challenge: challenge),
      throwsA(
        isA<ClientIntegrityException>().having(
          (e) => e.reasonCode,
          'reasonCode',
          'play_integrity_play_services_not_found',
        ),
      ),
    );
  });

  test('empty android token is an explicit failure', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => {
        'platform': 'android_play_integrity',
        'integrity_token': '',
      },
    );
    await expectLater(
      android().attest(challenge: challenge),
      throwsA(
        isA<ClientIntegrityException>().having(
          (e) => e.reasonCode,
          'reasonCode',
          'play_integrity_empty_response',
        ),
      ),
    );
  });

  test(
    'isSupported failure is surfaced, not reported as unsupported',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'play_integrity_internal_error');
      });
      final service = ClientIntegrityService(adapter: android());
      var fetched = false;
      await expectLater(
        service.obtainProof(
          action: 'auth_login',
          fetchChallenge: (platform, action) async {
            fetched = true;
            return challenge;
          },
        ),
        throwsA(
          isA<ClientIntegrityException>().having(
            (e) => e.reasonCode,
            'reasonCode',
            'play_integrity_internal_error',
          ),
        ),
      );
      expect(fetched, isFalse);
    },
  );

  test('missing native channel is surfaced as plugin unavailable', () async {
    final service = ClientIntegrityService(adapter: android());
    await expectLater(
      service.obtainProof(
        action: 'auth_login',
        fetchChallenge: (platform, action) async => challenge,
      ),
      throwsA(
        isA<ClientIntegrityException>().having(
          (e) => e.reasonCode,
          'reasonCode',
          'client_integrity_plugin_unavailable',
        ),
      ),
    );
  });

  group('android wiring', () {
    const kotlinDir = 'android/app/src/main/kotlin/io/trisaura/ansible_node';

    test('Gradle declares the Play Integrity SDK', () {
      final gradle = File('android/app/build.gradle.kts').readAsStringSync();
      expect(gradle, contains('com.google.android.play:integrity:'));
    });

    test('native client uses the typed classic API without reflection', () {
      final main = File('$kotlinDir/MainActivity.kt').readAsStringSync();
      final client = File('$kotlinDir/AndroidPlayIntegrity.kt')
          .readAsStringSync();
      expect(main, isNot(contains('com.google.android.play.core.integrity')));
      expect(main, contains('playIntegrity.requestToken(nonce, result)'));
      expect(
        client,
        contains('IntegrityTokenRequest.builder().setNonce(nonce)'),
      );
      expect(client, isNot(contains('Class.forName')));
      expect(client, isNot(contains('StandardIntegrity')));
    });
  });
}
