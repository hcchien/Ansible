import 'dart:async';

import 'package:flutter/foundation.dart';

/// Private, account/Core-scoped preferences and an explicit report outbox.
/// No content replica, credentials, or automatic moderation decisions.
class V3SafetyState extends ChangeNotifier {
  V3SafetyState({required this.load, required this.save});
  final Future<Map<String, dynamic>?> Function(String owner) load;
  final Future<void> Function(String owner, Map<String, dynamic> data) save;
  String? owner;
  bool ready = true;
  String? error;
  Set<String> _blocked = {};
  Map<String, Map<String, dynamic>> _pending = {};
  Future<void> _writes = Future.value();
  Future<void> Function(Map<String, dynamic>)? _send;
  int _generation = 0;
  int? _flushing;
  Timer? _retry;
  bool _disposed = false;
  Set<String> get blocked => Set.unmodifiable(_blocked);
  int get pendingCount => _pending.length;
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> activate(
    String? did,
    Future<void> Function(Map<String, dynamic>)? send,
  ) async {
    _retry?.cancel();
    final generation = ++_generation;
    owner = did;
    _send = send;
    _blocked = {};
    _pending = {};
    error = null;
    ready = did == null;
    _notify();
    if (did == null) return;
    try {
      await _writes;
      final data = await load(did);
      if (_disposed || generation != _generation) return;
      _blocked = Set<String>.from(data?['blocked'] as List? ?? []);
      _pending = (data?['pending'] as Map? ?? {}).map(
        (key, value) =>
            MapEntry(key.toString(), Map<String, dynamic>.from(value as Map)),
      );
      ready = true;
    } catch (_) {
      if (_disposed || generation != _generation) return;
      error = 'safety_storage_unavailable';
    }
    _notify();
  }

  Future<void> _change(
    void Function(Set<String>, Map<String, Map<String, dynamic>>) change,
  ) {
    final generation = _generation;
    final did = owner;
    final operation = _writes.then((_) async {
      if (_disposed || generation != _generation || did == null || !ready) {
        throw StateError('safety_account_unavailable');
      }
      final blocked = {..._blocked};
      final pending = {..._pending};
      change(blocked, pending);
      await save(did, {'blocked': blocked.toList(), 'pending': pending});
      if (_disposed || generation != _generation) return;
      _blocked = blocked;
      _pending = pending;
      error = null;
      _notify();
    });
    _writes = operation.catchError((Object _) {});
    return operation;
  }

  Future<bool> report({
    required String authorDid,
    required String entityType,
    required String entityId,
    required String reasonCode,
    String? note,
    bool block = false,
  }) async {
    if (authorDid.isEmpty || authorDid == owner) {
      throw ArgumentError('invalid_author');
    }
    final generation = _generation;
    final event = block ? 'block_user' : 'report_content';
    final id = '$event:$entityType:$entityId';
    await _change((blocked, pending) {
      if (block) blocked.add(authorDid);
      pending.putIfAbsent(
        id,
        () => {
          'event_type': event,
          'entity_type': entityType,
          'entity_id': entityId,
          'reason_code': reasonCode,
          if (note != null) 'note': note,
        },
      );
    });
    // Persistence and notification happen before any network request: all
    // rendered copies disappear even when the operator endpoint is offline.
    await flush();
    return generation == _generation && !_pending.containsKey(id);
  }

  Future<void> unblock(String did) =>
      _change((blocked, _) => blocked.remove(did));

  Future<void> flush() => _flush(retryOnce: true);

  Future<void> _flush({required bool retryOnce}) async {
    final generation = _generation;
    final send = _send;
    if (_disposed || !ready || send == null || _flushing == generation) return;
    _retry?.cancel();
    _flushing = generation;
    final attempted = <String>{};
    try {
      // New entries arriving during a send are handled by this same flush.
      while (_pending.isNotEmpty && generation == _generation && !_disposed) {
        final entry = _pending.entries
            .where((e) => !attempted.contains(e.key))
            .firstOrNull;
        if (entry == null) break;
        attempted.add(entry.key);
        try {
          await send(entry.value);
          if (generation != _generation || _disposed) return;
          await _change((_, pending) => pending.remove(entry.key));
        } catch (_) {
          // Retain the durable event. Resume, refresh, and manual Retry all
          // retry it under the originating account only.
          if (generation == _generation && !_disposed) {
            error = 'report_delivery_pending';
            _notify();
          }
          // One unavailable/removed target must not hold up other reports.
          continue;
        }
      }
    } finally {
      if (_flushing == generation) _flushing = null;
      // One bounded retry for a lost response, even if the user stays on
      // the same screen. Never keep a periodic background poll running.
      if (retryOnce &&
          !_disposed &&
          generation == _generation &&
          _pending.isNotEmpty) {
        _retry = Timer(const Duration(seconds: 10), () {
          if (!_disposed && generation == _generation) {
            unawaited(_flush(retryOnce: false));
          }
        });
      }
    }
  }

  @override
  void dispose() {
    _retry?.cancel();
    _disposed = true;
    _generation++;
    super.dispose();
  }
}
