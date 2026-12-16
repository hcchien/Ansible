import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_environment.dart';
import 'apns_push_token_provider.dart';
import 'push_registration_service.dart';
import 'v3_notification_read_store.dart';
import 'v3_thin_client_service.dart';

class V3Notifications extends ChangeNotifier {
  V3Notifications(
    this.service, {
    V3NotificationReadStore? readStore,
    PushTokenProvider? pushProvider,
    this.pollInterval = AppEnvironment.notificationPollInterval,
  }) : readStore =
           readStore ??
           V3NotificationReadStore(origin: service.relayClient.baseUrl),
       pushProvider = pushProvider ?? ApnsPushTokenProvider() {
    service.addListener(_sessionChanged);
    service.beforeLogout = _prepareLogout;
    if (this.pushProvider case ApnsPushTokenProvider provider) {
      provider.onWake(refresh);
    }
    _sessionChanged();
  }
  final V3ThinClientService service;
  final Duration pollInterval;
  Timer? _pollTimer;
  bool _pollingEnabled = true;

  void setPollingEnabled(bool enabled) {
    _pollingEnabled = enabled;
    _restartPolling();
  }

  void _restartPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
    if (!_pollingEnabled || _token == null || _disposed) return;
    _pollTimer = Timer.periodic(
      pollInterval > Duration.zero ? pollInterval : const Duration(minutes: 5),
      (_) {
        if (!busy) unawaited(refresh());
      },
    );
  }

  final V3NotificationReadStore readStore;
  final PushTokenProvider pushProvider;
  List<Map<String, dynamic>> items = [];
  Set<String> _read = {};
  String? nextCursor;
  String? error;
  bool _failedMore = false;
  bool get failedMore => error == 'notifications_unavailable' && _failedMore;
  bool busy = false;
  bool pushEnabled = false;
  bool pushBusy = false;
  final Map<String, bool> categories = {
    'reply': true,
    'mention': true,
    'follow': true,
    'reaction': true,
  };
  String? _token;
  int _epoch = 0;
  bool _disposed = false;
  bool _loggingOut = false;
  Future<void> _pushQueue = Future.value();
  Future<void> _readQueue = Future.value();
  int get unread => items.where((item) => !isRead(item)).length;
  bool isRead(Map<String, dynamic> item) =>
      _read.contains(item['id']) ||
      (item['readAliases'] as List? ?? []).any(_read.contains);
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _sessionChanged() {
    final next = service.isAuthenticated ? service.session?.sessionToken : null;
    if (_token == next) return;
    final previous = _token;
    if (previous != null && !_loggingOut) {
      unawaited(unregister(previous).catchError((Object _) {}));
    }
    _token = next;
    _loggingOut = false;
    _epoch++;
    items = [];
    _read = {};
    nextCursor = null;
    error = null;
    pushEnabled = false;
    busy = false;
    _notify();
    _restartPolling();
  }

  Future<void> refresh({bool more = false}) async {
    if (busy ||
        _token == null ||
        !service.isAuthenticated ||
        _loggingOut ||
        _disposed ||
        (more && nextCursor == null)) {
      return;
    }
    final token = _token!;
    final did = service.account!.did;
    final epoch = ++_epoch;
    busy = true;
    error = null;
    _notify();
    try {
      final page = await service.relayClient.notifications(
        sessionToken: token,
        cursor: more ? nextCursor : null,
      );
      if (_disposed || epoch != _epoch || _token != token) return;
      if (page['account_did'] != did) {
        throw StateError('notification_account_mismatch');
      }
      final pendingRead = _readQueue.then(
        (_) => readStore.load(
          did,
          (page['source_dids'] as List? ?? []).whereType<String>().toList(),
        ),
      );
      _readQueue = pendingRead.then<void>((_) {}).catchError((Object _) {});
      final read = await pendingRead;
      final enabled = await readStore.pushEnabled(did);
      final prefs = await SharedPreferences.getInstance();
      if (_disposed || epoch != _epoch || _token != token) return;
      for (final category in categories.keys) {
        categories[category] =
            prefs.getBool('elix-notification-pref.$category') ?? true;
      }
      _read = {...read, ..._read};
      if (!pushBusy) pushEnabled = enabled;
      final byId = <String, Map<String, dynamic>>{
        if (more)
          for (final item in items) item['id'] as String: item,
      };
      for (final item in (page['items'] as List? ?? []).whereType<Map>()) {
        final category = switch (item['type']) {
          'mention' => 'mention',
          'new_follower' => 'follow',
          'reaction' => 'reaction',
          _ => 'reply',
        };
        if (categories[category] == true) {
          byId[item['id'] as String] = Map<String, dynamic>.from(item);
        }
      }
      items = byId.values.toList()
        ..sort(
          (a, b) =>
              (b['createdAt'] as String).compareTo(a['createdAt'] as String),
        );
      nextCursor = page['next_cursor'] as String?;
      if (enabled && !pushBusy) {
        unawaited(
          _queuePush(() => _register(token, did)).catchError((Object _) {
            if (!_disposed && _token == token) {
              error = 'push_unavailable';
              _notify();
            }
          }),
        );
      }
    } catch (_) {
      if (!_disposed && epoch == _epoch) {
        _failedMore = more;
        error = 'notifications_unavailable';
      }
    } finally {
      if (!_disposed && epoch == _epoch) {
        busy = false;
        _notify();
      }
    }
  }

  Future<void> markRead(Iterable<String> ids) {
    final did = service.account?.did;
    if (did == null) return Future.value();
    _read.addAll(ids);
    final snapshot = {..._read};
    final write = _readQueue.then((_) async {
      final stored = await readStore.load(did, []);
      await readStore.save(did, {...stored, ...snapshot});
    });
    _readQueue = write.catchError((Object _) {});
    _notify();
    return write;
  }

  Future<void> _queuePush(Future<void> Function() work) {
    final task = _pushQueue.then((_) => work());
    _pushQueue = task.catchError((Object _) {});
    return task;
  }

  Future<void> _register(String token, String did) async {
    if (_token != token || _disposed || _loggingOut || !pushEnabled) return;
    final device = await pushProvider.currentToken();
    if (device == null) throw StateError('push_unavailable');
    final prefs = await SharedPreferences.getInstance();
    final categories = [
      'reply',
      'mention',
      'follow',
      'reaction',
    ].where((c) => prefs.getBool('elix-notification-pref.$c') ?? true).toList();
    if (_token != token || _disposed || _loggingOut || !pushEnabled) return;
    await service.relayClient.registerPush(
      sessionToken: token,
      deviceId: await PushRegistrationService.deviceId(),
      token: device.token,
      platform: device.platform,
      categories: categories,
    );
    if (_token != token || _disposed || _loggingOut || !pushEnabled) {
      await service.relayClient.unregisterPush(
        sessionToken: token,
        deviceId: await PushRegistrationService.deviceId(),
      );
    }
  }

  Future<void> unregister(String token) => _queuePush(() async {
    await service.relayClient.unregisterPush(
      sessionToken: token,
      deviceId: await PushRegistrationService.deviceId(),
    );
  });
  Future<void> _prepareLogout(String token) {
    _loggingOut = true;
    return unregister(token);
  }

  Future<void> setPush(bool enabled) async {
    final token = _token;
    final did = service.account?.did;
    if (token == null || did == null || pushBusy) return;
    pushBusy = true;
    error = null;
    _notify();
    final previous = pushEnabled;
    pushEnabled = enabled;
    try {
      if (enabled) {
        await _queuePush(() => _register(token, did));
      } else {
        await unregister(token);
      }
      await readStore.setPushEnabled(did, enabled);
      if (_token == token) pushEnabled = enabled;
    } catch (_) {
      if (_token == token) {
        pushEnabled = previous;
        error = 'push_unavailable';
      }
    } finally {
      pushBusy = false;
      _notify();
    }
  }

  Future<void> setCategory(String category, bool enabled) async {
    if (!categories.containsKey(category)) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('elix-notification-pref.$category', enabled);
    categories[category] = enabled;
    await refresh();
  }

  @override
  void dispose() {
    _disposed = true;
    _pollTimer?.cancel();
    _epoch++;
    service.removeListener(_sessionChanged);
    if (service.beforeLogout == _prepareLogout) service.beforeLogout = null;
    if (pushProvider case ApnsPushTokenProvider provider) provider.dispose();
    super.dispose();
  }
}
