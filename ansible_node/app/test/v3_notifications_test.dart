import 'dart:convert';

import 'package:fake_async/fake_async.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ansible_node/services/app_view_timeline_client.dart';
import 'package:ansible_node/services/client_integrity_service.dart';
import 'package:ansible_node/services/v3_relay_client.dart';
import 'package:ansible_node/services/v3_session_store.dart';
import 'package:ansible_node/services/v3_silent_wallet_store.dart';
import 'package:ansible_node/services/v3_thin_client_service.dart';
import 'package:ansible_node/services/v3_verification_client.dart';
import 'package:ansible_node/services/v3_notifications.dart';
import 'package:ansible_node/services/v3_notification_read_store.dart';
import 'package:ansible_node/services/push_registration_service.dart';

class PushProvider implements PushTokenProvider {
  @override
  Future<PushDeviceToken?> currentToken() async =>
      const PushDeviceToken(token: 'device-token', platform: 'apns');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('notifications preserve reads, renew push by session, and unregister before logout', () async {
    final requests = <http.Request>[];
    const origin = 'https://relay.example';
    const account = V3AccountState(
      did: 'new',
      handle: 'new',
      custodyClass: 'hosted_custody',
      trustTier: V3TrustTier.lv0Guest,
    );
    final client = MockClient((request) async {
      requests.add(request);
      final data = switch (request.url.path) {
        '/api/v3/auth/me' => {'account': account.toJson()},
        '/api/v3/notifications' => {
          'account_did': 'new',
          'source_dids': ['old'],
          'items': [
            {
              'id': 'reply:one',
              'type': 'reply_to_thread',
              'createdAt': '2026-12-01T00:00:00Z',
              'readAliases': [],
            },
            {
              'id': 'reply:two',
              'type': 'reply_to_thread',
              'createdAt': '2026-12-02T00:00:00Z',
              'readAliases': [],
            },
          ],
          'has_more': false,
        },
        _ => <String, Object?>{},
      };
      return http.Response(
        jsonEncode(data),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final sessionStore = V3SessionStore(storage: InMemoryV3Store())
      ..bindToOrigin(origin);
    await sessionStore.save(
      const V3SessionState(
        sessionId: 'session',
        sessionToken: 'token',
        account: account,
      ),
    );
    final service = V3ThinClientService(
      relayClient: V3RelayClient(baseUrl: origin, client: client),
      appViewClient: AppViewTimelineClient(baseUrl: origin, client: client),
      integrityService: ClientIntegrityService(),
      sessionStore: sessionStore,
      verificationClient: V3VerificationClient(baseUrl: origin, client: client),
      silentWalletStore: V3SilentWalletStore(storage: InMemoryV3Store()),
    );
    final readStore = V3NotificationReadStore(
      origin: origin,
      importer: (_) async => (ids: {'reply:one'}, matched: true),
    );
    final notifications = V3Notifications(
      service,
      readStore: readStore,
      pushProvider: PushProvider(),
    );
    addTearDown(() {
      notifications.dispose();
      service.dispose();
    });
    await service.restoreSession();
    expect(
      requests.where((r) => r.url.path == '/api/v3/notifications'),
      isEmpty,
    );
    final logoutHook = service.beforeLogout;
    fakeAsync((clock) {
      final polling = V3Notifications(service, pushProvider: PushProvider());
      final before = requests.length;
      clock.elapse(const Duration(minutes: 4));
      expect(requests.length, before);
      clock.elapse(const Duration(minutes: 1));
      clock.flushMicrotasks();
      expect(
        requests.where((r) => r.url.path == '/api/v3/notifications').length,
        1,
      );
      polling.setPollingEnabled(false);
      final paused = requests.length;
      clock.elapse(const Duration(minutes: 10));
      expect(requests.length, paused);
      polling.setPollingEnabled(true);
      clock.elapse(const Duration(minutes: 4));
      expect(requests.length, paused);
      polling.dispose();
      clock.elapse(const Duration(minutes: 10));
      expect(requests.length, paused);
    });
    service.beforeLogout = logoutHook;
    final beforeRefresh = requests
        .where((r) => r.url.path == '/api/v3/notifications')
        .length;
    final firstRefresh = notifications.refresh();
    final duplicateRefresh = notifications.refresh();
    await Future.wait([firstRefresh, duplicateRefresh]);
    expect(
      requests.where((r) => r.url.path == '/api/v3/notifications').length,
      beforeRefresh + 1,
    );
    expect(notifications.unread, 1);
    expect(requests.where((r) => r.url.path == '/api/v3/push/tokens'), isEmpty);
    await notifications.markRead(['reply:two']);
    await notifications.refresh();
    expect(notifications.unread, 0);
    await notifications.setCategory('reply', false);
    expect(notifications.items, isEmpty);
    await notifications.setCategory('reply', true);
    expect(notifications.items.length, 2);
    expect(notifications.unread, 0);
    await notifications.setPush(true);
    expect(notifications.pushEnabled, true);
    final registration = requests.lastWhere(
      (r) => r.url.path == '/api/v3/push/tokens',
    );
    expect(registration.headers['authorization'], 'Bearer token');
    expect(jsonDecode(registration.body)['push_token'], 'device-token');
    expect(jsonDecode(registration.body).containsKey('subject_did'), false);
    await service.logout();
    expect(notifications.items, isEmpty);
    final paths = requests.map((r) => r.url.path).toList();
    expect(
      paths.lastIndexOf('/api/v3/push/tokens/unregister'),
      greaterThanOrEqualTo(0),
    );
    expect(
      paths.lastIndexOf('/api/v3/push/tokens/unregister'),
      lessThan(paths.lastIndexOf('/api/v3/auth/logout')),
    );
  });
}
