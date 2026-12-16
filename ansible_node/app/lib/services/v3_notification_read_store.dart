import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

import 'canonical_identity_store.dart';

typedef LegacyReadImport = ({Set<String> ids, bool matched});

/// Imports read markers only. Never opens the old Drift schema or starts sync.
Future<LegacyReadImport> importLegacyNotificationReads(
  List<String> sources,
) async {
  final identity = await SecureCanonicalIdentityStore().load();
  if (identity == null || !sources.contains(identity.did)) {
    return (ids: <String>{}, matched: false);
  }
  final file = File(
    p.join((await getApplicationSupportDirectory()).path, 'ansible.db'),
  );
  if (!await file.exists()) return (ids: <String>{}, matched: true);
  return (ids: readLegacyNotificationIds(file.path), matched: true);
}

Set<String> readLegacyNotificationIds(String path) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    final tables = db.select(
      "SELECT name FROM sqlite_master WHERE type='table' AND name='notifications'",
    );
    if (tables.isEmpty) return {};
    return db
        .select(
          "SELECT dedup_key FROM notifications WHERE read_at IS NOT NULL AND type IN ('reply_to_thread','reply_to_post','mention','new_follower') ORDER BY read_at DESC",
        )
        .map((r) => r['dedup_key'] as String)
        .toSet();
  } finally {
    db.dispose();
  }
}

class V3NotificationReadStore {
  V3NotificationReadStore({
    required String origin,
    Future<LegacyReadImport> Function(List<String>)? importer,
  }) : origin = Uri.parse(origin).origin,
       _importer = importer ?? importLegacyNotificationReads;
  final String origin;
  final Future<LegacyReadImport> Function(List<String>) _importer;
  String key(String did) => 'elix.v3.notification.read.$origin.$did';
  String pushKey(String did) => 'elix.v3.notification.push.$origin.$did';
  Future<Set<String>> load(String did, List<String> sources) async {
    final prefs = await SharedPreferences.getInstance();
    final ids = <String>{};
    for (final source in sources) {
      ids.addAll(prefs.getStringList(key(source)) ?? []);
    }
    ids.addAll(prefs.getStringList(key(did)) ?? []);
    final importedSources = prefs.getStringList('${key(did)}.imported') ?? [];
    if (sources.isNotEmpty &&
        sources.any((s) => !importedSources.contains(s))) {
      try {
        final legacy = await _importer(sources);
        ids.addAll(legacy.ids);
        await save(did, ids);
        // A global V2 push preference belongs only to the verified local source.
        if (legacy.matched && !prefs.containsKey(pushKey(did))) {
          await prefs.setBool(
            pushKey(did),
            prefs.getBool('elix-push-wake-enabled') ?? false,
          );
        }
        if (legacy.matched) {
          await prefs.setStringList('${key(did)}.imported', sources);
        }
      } catch (_) {
        // Missing/unreadable legacy storage is retried on a later refresh.
      }
    }
    await save(did, ids);
    return ids;
  }

  Future<void> save(String did, Set<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    final values = ids.toList();
    await prefs.setStringList(key(did), values);
  }

  Future<bool> pushEnabled(String did) async =>
      (await SharedPreferences.getInstance()).getBool(pushKey(did)) ?? false;
  Future<void> setPushEnabled(String did, bool enabled) async =>
      (await SharedPreferences.getInstance()).setBool(pushKey(did), enabled);
}
