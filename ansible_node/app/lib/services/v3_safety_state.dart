import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'v3_report_categories.dart';

enum V3ReportFailure {
  network,
  rejected,
  unsupportedCategory,
  unauthorized,
  rateLimited,
  contentUnavailable,
  categoryMismatch,
  invalidSourceUrl,
  invalidSignals,
}

enum V3ReportReviewer {
  platform,
  board;

  static V3ReportReviewer? parse(Map<String, dynamic> response) {
    final event = response['event'];
    final value = event is Map ? event['reviewer'] : null;
    return switch (value) {
      'platform' => V3ReportReviewer.platform,
      'board' => V3ReportReviewer.board,
      _ => null,
    };
  }
}

class V3ReportReceipt {
  const V3ReportReceipt({
    required this.id,
    this.duplicate = false,
    this.reasonCode,
    this.reviewer,
  });
  final int id;
  final bool duplicate;
  final String? reasonCode;
  final V3ReportReviewer? reviewer;
}

class V3PendingReportConflict implements Exception {
  const V3PendingReportConflict();
}

class V3ReportDeliveryError {
  const V3ReportDeliveryError(this.failure, {this.retryAfter});
  final V3ReportFailure failure;
  final Duration? retryAfter;
}

class _DeliveryInfo {
  const _DeliveryInfo(this.failure, {this.retryAt, this.existingReason});
  final V3ReportFailure failure;
  final DateTime? retryAt;
  final String? existingReason;

  Map<String, dynamic> toJson() => {
    'failure': failure.name,
    if (retryAt != null) 'retry_at': retryAt!.toUtc().toIso8601String(),
    if (existingReason != null) 'existing_reason': existingReason,
  };

  static _DeliveryInfo? parse(Object? value) {
    if (value is! Map) return null;
    final failure = V3ReportFailure.values
        .where((f) => f.name == value['failure'])
        .firstOrNull;
    if (failure == null) return null;
    final at = value['retry_at'];
    final reason = value['existing_reason'];
    return _DeliveryInfo(
      failure,
      retryAt: at is String ? DateTime.tryParse(at) : null,
      existingReason: reason is String ? reason : null,
    );
  }
}

class V3PendingReport {
  const V3PendingReport({
    required this.id,
    required this.reasonCode,
    required this.blocked,
    this.note,
    this.entityType = '',
    this.entityId = '',
    this.failure,
    this.retryAt,
    this.existingReason,
    this.sending = false,
    this.authorDid = '',
    this.accountReport = false,
    this.details,
    this.sourceUrl,
    this.signals = const [],
  });
  final String? sourceUrl;
  final List<String> signals;
  final String authorDid;
  final bool accountReport;
  final Map<String, dynamic>? details;
  final String id;
  final String reasonCode;
  final String? note;
  final bool blocked;
  final String entityType;
  final String entityId;
  final V3ReportFailure? failure;
  final DateTime? retryAt;
  final String? existingReason;
  final bool sending;

  bool get permanentlyFailed =>
      failure == V3ReportFailure.contentUnavailable ||
      failure == V3ReportFailure.rejected ||
      failure == V3ReportFailure.unsupportedCategory ||
      failure == V3ReportFailure.categoryMismatch;

  bool rateLimitedAt(DateTime now) =>
      failure == V3ReportFailure.rateLimited &&
      retryAt != null &&
      now.isBefore(retryAt!);

  bool canRetry(DateTime now) =>
      !sending &&
      !rateLimitedAt(now) &&
      failure != V3ReportFailure.contentUnavailable &&
      failure != V3ReportFailure.categoryMismatch;
}

typedef V3ReportDetailSender =
    Future<V3ReportReceipt> Function(Map<String, dynamic> report);

/// Private, account/Core-scoped preferences and an explicit report outbox.
/// No content replica, credentials, or automatic moderation decisions.
class V3SafetyState extends ChangeNotifier {
  V3SafetyState({
    required this.load,
    required this.save,
    this.classifyFailure,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final V3ReportDeliveryError Function(Object error)? classifyFailure;
  final DateTime Function() _now;
  final Future<Map<String, dynamic>?> Function(String owner) load;
  final Future<void> Function(String owner, Map<String, dynamic> data) save;
  String? owner;
  bool ready = true;
  String? error;
  Set<String> _blocked = {};
  Map<String, Map<String, dynamic>> _pending = {};
  Future<void> _writes = Future.value();
  Future<void> Function(Map<String, dynamic>)? _send;
  V3ReportDetailSender? _sendDetailed;
  int _generation = 0;
  int? _flushing;
  Future<void>? _activeFlush;
  String? _inFlight;
  final Map<String, _DeliveryInfo> _failures = {};
  final Map<String, V3ReportReceipt> _receipts = {};
  final Map<String, Map<String, dynamic>> _contexts = {};
  Timer? _retry;
  bool _disposed = false;

  int get generation => _generation;
  DateTime get now => _now();
  Set<String> get blocked => Set.unmodifiable(_blocked);
  int get pendingCount => _pending.length;
  V3ReportReceipt? receipt(String id) => _receipts[id];

  // B1b deduplicates by reporter, event type, target and reason.
  static String reportId(
    String entityType,
    String entityId,
    bool block,
    String reasonCode,
  ) =>
      [
        block ? 'block_user' : 'report_content',
        entityType,
        entityId,
        reasonCode,
      ].join(':');

  List<V3PendingReport> get pendingReports => List.unmodifiable([
    for (final entry in _pending.entries)
      V3PendingReport(
        id: entry.key,
        reasonCode: entry.value['reason_code']?.toString() ?? '',
        note: entry.value['note'] as String?,
        blocked: entry.value['event_type'] == 'block_user',
        entityType: entry.value['entity_type']?.toString() ?? '',
        entityId: entry.value['entity_id']?.toString() ?? '',
        failure: _failures[entry.key]?.failure,
        retryAt: _failures[entry.key]?.retryAt,
        existingReason: _failures[entry.key]?.existingReason,
        sending: _inFlight == entry.key,
        authorDid: _contexts[entry.key]?['author_did'] as String? ?? '',
        accountReport: _contexts[entry.key]?['account_report'] == true ||
            entry.value['entity_type'] == 'profile',
        sourceUrl: entry.value['source_url'] is String
            ? entry.value['source_url'] as String
            : null,
        signals: entry.value['signals'] is List
            ? List<String>.unmodifiable(
                (entry.value['signals'] as List).whereType<String>(),
              )
            : const <String>[],
        details: _contexts[entry.key]?['details'] is Map
            ? Map<String, dynamic>.unmodifiable(
                Map<String, dynamic>.from(
                  _contexts[entry.key]!['details'] as Map,
                ),
              )
            : null,
      ),
  ]);

  V3PendingReport? pendingReport(String id) {
    for (final report in pendingReports) {
      if (report.id == id) return report;
    }
    return null;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> activate(
    String? did,
    Future<void> Function(Map<String, dynamic>)? send, {
    V3ReportDetailSender? sendDetailed,
  }) async {
    _retry?.cancel();
    final generation = ++_generation;
    owner = did;
    _send = send;
    _sendDetailed = sendDetailed;
    _blocked = {};
    _pending = {};
    _failures.clear();
    _receipts.clear();
    _contexts.clear();
    _inFlight = null;
    error = null;
    ready = did == null;
    _notify();
    if (did == null) return;
    try {
      await _writes;
      final data = await load(did);
      if (_disposed || generation != _generation) return;
      _blocked = Set<String>.from(data?['blocked'] as List? ?? []);
      final migrated = <String, String>{};
      _pending = {};
      for (final entry in (data?['pending'] as Map? ?? {}).entries) {
        final oldKey = entry.key.toString();
        final value = Map<String, dynamic>.from(entry.value as Map);
        final event = value['event_type'];
        final type = value['entity_type'];
        final id = value['entity_id'];
        final reason = value['reason_code'];
        var key = oldKey;
        if (event is String &&
            type is String &&
            id is String &&
            reason is String &&
            oldKey == [event, type, id].join(':')) {
          key = reportId(type, id, event == 'block_user', reason);
        }
        // Never discard or overwrite an entry during migration.
        while (_pending.containsKey(key)) {
          key = [key, 'restored'].join(':');
        }
        migrated[oldKey] = key;
        _pending[key] = value;
      }
      final metadata = data?['pending_failures'];
      if (metadata is Map) {
        for (final entry in metadata.entries) {
          final key = migrated[entry.key.toString()] ?? entry.key.toString();
          final info = _DeliveryInfo.parse(entry.value);
          if (_pending.containsKey(key) && info != null) {
            _failures[key] = info;
          }
        }
      }
      final contexts = data?['pending_contexts'];
      if (contexts is Map) {
        for (final entry in contexts.entries) {
          final key = migrated[entry.key.toString()] ?? entry.key.toString();
          if (_pending.containsKey(key) && entry.value is Map) {
            _contexts[key] = Map<String, dynamic>.from(entry.value as Map);
          }
        }
      }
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
      final metadata = <String, dynamic>{
        for (final entry in _failures.entries)
          if (pending.containsKey(entry.key)) entry.key: entry.value.toJson(),
      };
      await save(did, {
        'blocked': blocked.toList(),
        'pending': pending,
        if (metadata.isNotEmpty) 'pending_failures': metadata,
        if (_contexts.keys.any(pending.containsKey))
          'pending_contexts': {
            for (final entry in _contexts.entries)
              if (pending.containsKey(entry.key)) entry.key: entry.value,
          },
      });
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
    bool accountReport = false,
    bool preserveExisting = false,
    Map<String, dynamic>? details,
    String? sourceUrl,
    List<String>? signals,
    void Function()? onSaved,
  }) async {
    if (authorDid.isEmpty || authorDid == owner) {
      throw ArgumentError('invalid_author');
    }
    final invalid = V3ReportCategories.validate(
      reasonCode,
      note,
      entityType: entityType,
      accountReport: accountReport,
    );
    if (invalid != null) throw ArgumentError(invalid);
    final fields = V3ReportCategories.detailFields(
      reasonCode,
      sourceUrl: sourceUrl,
      signals: signals,
    );
    final generation = _generation;
    final event = block ? 'block_user' : 'report_content';
    final id = reportId(entityType, entityId, block, reasonCode);
    _receipts.remove(id);
    await _change((blocked, pending) {
      final existing = pending[id];
      if (preserveExisting &&
          existing != null &&
          !_sameReport(existing, _contexts[id], reasonCode, note, fields)) {
        throw const V3PendingReportConflict();
      }
      if (block) blocked.add(authorDid);
      if (!pending.containsKey(id)) {
        _contexts[id] = {
          'author_did': authorDid,
          'account_report': accountReport,
          if (details != null) 'details': Map<String, dynamic>.from(details),
        };
      }
      pending.putIfAbsent(
        id,
        () => {
          'event_type': event,
          'entity_type': entityType,
          'entity_id': entityId,
          'reason_code': reasonCode,
          if (note != null) 'note': note,
          ...fields,
        },
      );
    });
    if (generation != _generation || _disposed) {
      if (preserveExisting) throw StateError('safety_account_unavailable');
      return false;
    }
    onSaved?.call();
    // Persistence and notification happen before any network request: all
    // rendered copies disappear even when the operator endpoint is offline.
    if (preserveExisting) {
      return retryReport(id, expectedGeneration: generation, initial: true);
    }
    await flush();
    return generation == _generation && !_pending.containsKey(id);
  }

  static bool _sameReport(
    Map<String, dynamic> existing,
    Map<String, dynamic>? context,
    String reason,
    String? note,
    Map<String, dynamic> fields,
  ) {
    if (existing['reason_code'] != reason) return false;
    var existingNote = (existing['note'] ?? '').toString();
    final existingFields = <String, dynamic>{
      if (existing['source_url'] != null) 'source_url': existing['source_url'],
      if (existing['signals'] is List &&
          (existing['signals'] as List).isNotEmpty)
        'signals': existing['signals'],
    };
    // An older entry may keep its details in the note. Compare for conflict
    // detection only; the stored entry itself is sent unchanged.
    final previous = context?['details'];
    if (existingFields.isEmpty &&
        previous is Map &&
        existingNote.startsWith('[Elix report details v1]')) {
      final old = V3ReportDetails.restore(
        Map<String, dynamic>.from(previous),
        reason,
        existingNote,
      );
      try {
        existingFields.addAll(old.fields(reason));
        existingNote = old.text.trim();
      } on V3ReportDetailsException {
        return false;
      }
    }
    return existingNote == (note ?? '') &&
        jsonEncode(existingFields) == jsonEncode(fields);
  }

  /// Atomically replaces details rejected by the server, retaining the
  /// original queued entry and its target, then retries delivery.
  Future<bool> correctRejectedReport(
    String id, {
    required int expectedGeneration,
    required V3ReportDetails details,
  }) async {
    void check() {
      if (_disposed || expectedGeneration != _generation) {
        throw StateError('safety_account_unavailable');
      }
    }

    check();
    final active = _flushing == _generation ? _activeFlush : null;
    if (active != null) await active;
    check();
    final current = _pending[id];
    if (current == null) return true;
    final reason = current['reason_code']?.toString() ?? '';
    final context = _contexts[id];
    final note = details.text.trim();
    final invalid = V3ReportCategories.validate(
      reason,
      note,
      entityType: current['entity_type']?.toString(),
      accountReport:
          context?['account_report'] == true ||
          current['entity_type'] == 'profile',
    );
    if (invalid != null) throw ArgumentError(invalid);
    final fields = details.fields(reason);
    Map<String, dynamic>? previousContext;
    var changed = false;
    try {
      await _change((_, pending) {
        check();
        final existing = pending[id];
        final failure = _failures[id]?.failure;
        if (existing == null ||
            _inFlight == id ||
            (failure != V3ReportFailure.invalidSourceUrl &&
                failure != V3ReportFailure.invalidSignals)) {
          throw StateError('report_not_editable');
        }
        final next = Map<String, dynamic>.from(existing)
          ..remove('note')
          ..remove('source_url')
          ..remove('signals');
        if (note.isNotEmpty) next['note'] = note;
        next.addAll(fields);
        pending[id] = next;
        previousContext = _contexts[id];
        _contexts[id] = {
          ...?previousContext,
          'details': V3ReportDetails(
            text: note,
            signals: List<String>.from(fields['signals'] as List? ?? const []),
            source: fields['source_url'] as String? ?? '',
          ).toJson(),
        };
        changed = true;
      });
    } catch (_) {
      if (changed && !_disposed && expectedGeneration == _generation) {
        if (previousContext == null) {
          _contexts.remove(id);
        } else {
          _contexts[id] = previousContext!;
        }
      }
      rethrow;
    }
    check();
    return retryReport(id, expectedGeneration: expectedGeneration);
  }

  /// Manually retry one saved report without changing its contents.
  Future<bool> retryReport(
    String id, {
    required int expectedGeneration,
    bool initial = false,
  }) async {
    void check() {
      if (_disposed || expectedGeneration != _generation) {
        throw StateError('safety_account_unavailable');
      }
    }

    check();
    final active = _flushing == _generation ? _activeFlush : null;
    if (active != null) await active;
    check();
    if (!_pending.containsKey(id)) return true;
    // The active flush may just have attempted this same new report.
    if (initial && _failures.containsKey(id)) return false;
    await _flush(retryOnce: true, manualId: id);
    check();
    return !_pending.containsKey(id);
  }

  Future<void> cancelPending(
    String id, {
    required int expectedGeneration,
  }) async {
    if (_disposed || expectedGeneration != _generation) {
      throw StateError('safety_account_unavailable');
    }
    if (_inFlight == id) throw StateError('report_sending');
    if (!_pending.containsKey(id)) return;
    await _change((_, pending) {
      if (_inFlight == id) throw StateError('report_sending');
      pending.remove(id);
    });
    if (_generation == expectedGeneration && !_disposed) {
      _failures.remove(id);
      if (_pending.isEmpty) _retry?.cancel();
      _notify();
    }
  }

  Future<void> unblock(String did) =>
      _change((blocked, _) => blocked.remove(did));

  Future<void> retryAll() => _flush(retryOnce: true, manualAll: true);

  Future<void> flush() => _flush(retryOnce: true);

  bool _automatic(String id) {
    final info = _failures[id];
    if (info == null) return true;
    // Return to manual retry after a rate limit; other permanent or
    // authentication failures also wait for an explicit user action.
    return info.failure == V3ReportFailure.network;
  }

  Future<void> _flush({
    required bool retryOnce,
    String? manualId,
    bool manualAll = false,
  }) {
    if (_disposed ||
        !ready ||
        (_send == null && _sendDetailed == null) ||
        _flushing == _generation) {
      return Future.value();
    }
    return _activeFlush = _runFlush(
      retryOnce: retryOnce,
      manualId: manualId,
      manualAll: manualAll,
    );
  }

  Future<void> _runFlush({
    required bool retryOnce,
    String? manualId,
    bool manualAll = false,
  }) async {
    final generation = _generation;
    final send = _send;
    final detailed = _sendDetailed;
    _retry?.cancel();
    _flushing = generation;
    final attempted = <String>{};
    try {
      // New entries arriving during a send are handled by this same flush.
      while (_pending.isNotEmpty && generation == _generation && !_disposed) {
        final entry = _pending.entries
            .where((e) {
              if (attempted.contains(e.key)) return false;
              final pending = pendingReport(e.key)!;
              if (manualAll || manualId == e.key) {
                return pending.canRetry(_now());
              }
              return _automatic(e.key);
            })
            .firstOrNull;
        if (entry == null) break;
        attempted.add(entry.key);
        _inFlight = entry.key;
        try {
          V3ReportReceipt? received;
          if (detailed != null) {
            received = await detailed(Map.unmodifiable(entry.value));
          } else {
            await send!(entry.value);
          }
          if (generation != _generation || _disposed) return;
          if (received != null) {
            _receipts[entry.key] = received;
            final reason = received.reasonCode;
            if (reason != null && reason != entry.value['reason_code']) {
              _failures[entry.key] = _DeliveryInfo(
                V3ReportFailure.categoryMismatch,
                existingReason: reason,
              );
              await _change((_, _) {});
              continue;
            }
          }
          await _change((_, pending) => pending.remove(entry.key));
          if (generation == _generation && !_disposed) {
            _failures.remove(entry.key);
          }
        } catch (e) {
          // Retain the durable event. Resume, refresh, and manual Retry all
          // retry it under the originating account only.
          if (generation == _generation && !_disposed) {
            final failure =
                classifyFailure?.call(e) ??
                const V3ReportDeliveryError(V3ReportFailure.network);
            _failures[entry.key] = _DeliveryInfo(
              failure.failure,
              retryAt: failure.retryAfter == null
                  ? null
                  : _now().add(failure.retryAfter!),
            );
            try {
              await _change((_, _) {});
            } catch (_) {
              // The original report is already durable; retain failure in
              // memory if updating its retry metadata fails.
            }
            if (generation == _generation && !_disposed) {
              error = 'report_delivery_pending';
              _notify();
            }
          }
          // One unavailable/removed target must not hold up other reports.
          continue;
        } finally {
          if (generation == _generation) _inFlight = null;
        }
      }
    } finally {
      if (_flushing == generation) {
        _flushing = null;
        _activeFlush = null;
      }
      // One bounded retry for a lost response, even if the user stays on
      // the same screen. Never keep a periodic background poll running.
      if (retryOnce &&
          !_disposed &&
          generation == _generation &&
          _pending.keys.any(_automatic)) {
        _retry = Timer(const Duration(seconds: 10), () {
          if (!_disposed && generation == _generation) {
            unawaited(_flush(retryOnce: false));
          }
        });
      }
      if (generation == _generation) _notify();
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
