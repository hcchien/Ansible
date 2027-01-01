import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  const https = {
    'ANSIBLE_RELAY_BASE_URL': 'https://relay.example.org',
    'ANSIBLE_ISSUER_BASE_URL': 'https://issuer.example.org',
  };

  ProcessResult preview(Map<String, String> settings, [bool attach = false]) {
    return Process.runSync(
      '/bin/bash',
      [
        'scripts/install_ios_staging_release.sh',
        '--dry-run',
        if (attach) '--stay-attached',
      ],
      includeParentEnvironment: false,
      environment: {
        'PATH': '/usr/bin:/bin',
        'IOS_DEVICE_ID': 'test-device',
        ...settings,
      },
    );
  }

  group('iOS staging installer', () {
    test('LAN HTTP keeps Debug attached with local service defaults', () {
      final result = preview({'ANSIBLE_LOCAL_HOST_IP': '192.168.1.10'});
      expect(result.exitCode, 0, reason: result.stderr.toString());
      expect(result.stdout, contains('flutter run --debug '));
      expect(result.stdout, contains('ANSIBLE_APP_ENV=staging'));
      expect(
        result.stdout,
        contains('ANSIBLE_RELAY_BASE_URL=http://192.168.1.10:4001'),
      );
      expect(
        result.stdout,
        contains('ANSIBLE_ISSUER_BASE_URL=http://192.168.1.10:4002'),
      );
      expect(result.stdout, isNot(contains('--no-resident')));
    });

    test('HTTPS supports standalone or attached Release without en0', () {
      for (final attach in [true, false]) {
        final result = preview(https, attach);
        expect(result.exitCode, 0, reason: result.stderr.toString());
        expect(result.stdout, contains('flutter run --release '));
        expect(
          result.stdout,
          contains('ANSIBLE_ATPROTO_BASE_URL=https://relay.example.org'),
        );
        expect(result.stdout.toString().contains('--no-resident'), !attach);
      }
    });

    for (final key in [...https.keys, 'ANSIBLE_ATPROTO_BASE_URL']) {
      test('HTTP in $key selects attached Debug', () {
        final result = preview({...https, key: 'http://10.0.0.2:4001'});
        expect(result.exitCode, 0);
        expect(result.stdout, contains('flutter run --debug '));
        expect(result.stdout, isNot(contains('--no-resident')));
      });
    }

    test('rejects production and unsupported URL schemes', () {
      expect(preview({...https, 'ANSIBLE_APP_ENV': 'prod'}).exitCode, 2);
      expect(
        preview({...https, 'ANSIBLE_RELAY_BASE_URL': 'file:///tmp'}).exitCode,
        2,
      );
    });
  }, skip: Platform.isWindows);
}
