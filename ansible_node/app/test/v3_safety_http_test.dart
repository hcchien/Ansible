import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ansible_node/services/v3_safety_state.dart';
import 'package:ansible_node/services/v3_relay_client.dart';

void main() {
  final env = Platform.environment;
  test('P12 local block reaches isolated Relay over HTTP', () async {
    final relay = V3RelayClient(
      baseUrl: 'http://127.0.0.1:${int.parse(env["RELAY_TEST_PORT"]!)}',
    );
    addTearDown(relay.close);
    final safety = V3SafetyState(
      load: (_) async => null,
      save: (_, _) async {},
    );
    addTearDown(safety.dispose);
    await safety.activate(env['SYNTHETIC_READER'], (report) async {
      expect(safety.blocked, contains(env['SYNTHETIC_AUTHOR']));
      await relay.reportSafety(
        sessionToken: env['SYNTHETIC_TOKEN']!,
        report: report,
      );
    });
    for (var i = 0; i < 2; i++) {
      expect(
        await safety.report(
          authorDid: env['SYNTHETIC_AUTHOR']!,
          entityType: 'thread',
          entityId: 'safety-target',
          reasonCode: 'spam',
          note: '<script>測試</script>',
          block: true,
        ),
        isTrue,
      );
      expect(safety.pendingCount, 0);
    }
  }, skip: env['P12_HTTP'] != '1');
}
