import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:ansible_node/services/v3_notification_read_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('mapped read IDs merge locally, preserve old markers, and isolate accounts and origins', () async {
    var imports = 0;
    final store = V3NotificationReadStore(
      origin: 'https://relay.example',
      importer: (sources) async {
        expect(sources, ['old']);
        imports++;
        return (ids: {'reply:legacy'}, matched: true);
      },
    );
    await store.save('old', {'reply:old'});
    await store.save('new', {'mention:new'});
    await store.save('unrelated', {'reply:unrelated'});
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('elix-push-wake-enabled', true);
    expect(await store.load('new', ['old']), {
      'reply:old',
      'mention:new',
      'reply:legacy',
    });
    expect(await store.pushEnabled('new'), true);
    expect(await store.load('old', []), {'reply:old'});
    expect(await store.load('new', ['old']), {
      'reply:old',
      'mention:new',
      'reply:legacy',
    });
    expect(imports, 1);
    final other = V3NotificationReadStore(origin: 'https://other.example');
    expect(await other.load('new', []), isEmpty);
    expect(await store.pushEnabled('unrelated'), false);
  });
  test('unmatched legacy identity never enables push or copies local private metadata', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('elix-push-wake-enabled', true);
    final store = V3NotificationReadStore(
      origin: 'https://relay.example',
      importer: (_) async => (ids: <String>{}, matched: false),
    );
    expect(await store.load('new', ['old']), isEmpty);
    expect(await store.pushEnabled('new'), false);
  });
  test('legacy SQLite importer reads only public read markers and leaves database bytes intact', () async {
    final directory = await Directory.systemTemp.createTemp(
      'elix-notification-test-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final path = '${directory.path}/ansible.db';
    final db = sqlite3.open(path);
    db.execute(
      'CREATE TABLE notifications (dedup_key TEXT, type TEXT, read_at INTEGER)',
    );
    db.execute(
      "INSERT INTO notifications VALUES ('reply:read','reply_to_thread',1), ('reply:unread','reply_to_thread',NULL), ('messenger:private','messenger_message',2)",
    );
    db.dispose();
    final before = await File(path).readAsBytes();
    expect(readLegacyNotificationIds(path), {'reply:read'});
    expect(await File(path).readAsBytes(), before);
  });
}
