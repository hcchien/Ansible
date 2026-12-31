import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Device-local drafts. Keys include identity, composer kind and destination;
/// these records are never part of sync or publication queues.
class ComposerDraftStore {
  ComposerDraftStore({FlutterSecureStorage? storage})
    : _storage =
          storage ??
          const FlutterSecureStorage(
            iOptions: IOSOptions(
              accessibility: KeychainAccessibility.first_unlock_this_device,
            ),
          );
  final FlutterSecureStorage _storage;
  static final shared = ComposerDraftStore();
  static final Map<String, Future<void>> _writes = {};

  static String key(String did, String kind, String target) =>
      'elix.composer.v1.${base64Url.encode(utf8.encode(jsonEncode([did, kind, target])))}';

  Future<Map<String, dynamic>?> read(String key) async {
    await _writes[key];
    final value = await _storage.read(key: key);
    if (value == null) return null;
    return Map<String, dynamic>.from(jsonDecode(value) as Map);
  }

  Future<void> write(String key, Map<String, dynamic> value) =>
      _enqueue(key, () => _storage.write(key: key, value: jsonEncode(value)));
  Future<void> clear(String key) =>
      _enqueue(key, () => _storage.delete(key: key));

  Future<void> _enqueue(String key, Future<void> Function() action) {
    final future = (_writes[key] ?? Future<void>.value())
        .catchError((Object _) {})
        .then((_) => action());
    _writes[key] = future;
    void release() {
      if (identical(_writes[key], future)) _writes.remove(key);
    }

    future.then(
      (_) => release(),
      onError: (Object _, StackTrace _) => release(),
    );
    return future;
  }
}

/// Encrypted local record for a V3 composer draft (Keychain / Keystore).
class V3LocalDraftRecord {
  const V3LocalDraftRecord({
    required this.id,
    required this.ownerDid,
    required this.kind,
    this.postType,
    this.boardId,
    this.threadId,
    this.parentPostId,
    this.title = '',
    this.body = '',
    this.metadata = const {},
    this.deviceId,
    this.baseRevision = 0,
    this.etag,
    this.localVersion = 0,
    this.dirty = false,
    this.pendingDelete = false,
    this.idempotencyKey,
    this.pendingPublishPayload,
    this.pendingPublishEntityType,
    this.pendingPublishCreatedAt,
    this.publishUnknown = false,
    this.updatedAt,
    this.expiresAt,
  });

  final String id;
  final String ownerDid;
  final String kind; // 'post' | 'reply'
  final String? postType;
  final String? boardId;
  final String? threadId;
  final String? parentPostId;
  final String title;
  final String body;
  final Map<String, dynamic> metadata;
  final String? deviceId;
  final int baseRevision;
  final String? etag;
  final int localVersion;
  final bool dirty;
  final bool pendingDelete;
  final String? idempotencyKey;
  final Map<String, dynamic>? pendingPublishPayload;
  final String? pendingPublishEntityType;
  final DateTime? pendingPublishCreatedAt;
  final bool publishUnknown;
  final DateTime? updatedAt;
  final DateTime? expiresAt;

  bool get isPrivate => metadata['visibility'] == 'private';
  bool get hasUserText => title.trim().isNotEmpty || body.trim().isNotEmpty;
  bool get hasUnsyncedWork => dirty || pendingDelete || publishUnknown;

  V3LocalDraftRecord copyWith({
    String? id,
    String? ownerDid,
    String? kind,
    String? postType,
    bool clearPostType = false,
    String? boardId,
    bool clearBoardId = false,
    String? threadId,
    bool clearThreadId = false,
    String? parentPostId,
    bool clearParentPostId = false,
    String? title,
    String? body,
    Map<String, dynamic>? metadata,
    String? deviceId,
    int? baseRevision,
    String? etag,
    bool clearEtag = false,
    int? localVersion,
    bool? dirty,
    bool? pendingDelete,
    String? idempotencyKey,
    bool clearIdempotencyKey = false,
    Map<String, dynamic>? pendingPublishPayload,
    bool clearPendingPublish = false,
    String? pendingPublishEntityType,
    DateTime? pendingPublishCreatedAt,
    bool? publishUnknown,
    DateTime? updatedAt,
    DateTime? expiresAt,
  }) => V3LocalDraftRecord(
    id: id ?? this.id,
    ownerDid: ownerDid ?? this.ownerDid,
    kind: kind ?? this.kind,
    postType: clearPostType ? null : (postType ?? this.postType),
    boardId: clearBoardId ? null : (boardId ?? this.boardId),
    threadId: clearThreadId ? null : (threadId ?? this.threadId),
    parentPostId: clearParentPostId
        ? null
        : (parentPostId ?? this.parentPostId),
    title: title ?? this.title,
    body: body ?? this.body,
    metadata: metadata ?? Map<String, dynamic>.from(this.metadata),
    deviceId: deviceId ?? this.deviceId,
    baseRevision: baseRevision ?? this.baseRevision,
    etag: clearEtag ? null : (etag ?? this.etag),
    localVersion: localVersion ?? this.localVersion,
    dirty: dirty ?? this.dirty,
    pendingDelete: pendingDelete ?? this.pendingDelete,
    idempotencyKey: clearIdempotencyKey
        ? null
        : (idempotencyKey ?? this.idempotencyKey),
    pendingPublishPayload: clearPendingPublish
        ? null
        : (pendingPublishPayload ?? this.pendingPublishPayload),
    pendingPublishEntityType: clearPendingPublish
        ? null
        : (pendingPublishEntityType ?? this.pendingPublishEntityType),
    pendingPublishCreatedAt: clearPendingPublish
        ? null
        : (pendingPublishCreatedAt ?? this.pendingPublishCreatedAt),
    publishUnknown: publishUnknown ?? this.publishUnknown,
    updatedAt: updatedAt ?? this.updatedAt,
    expiresAt: expiresAt ?? this.expiresAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'owner_did': ownerDid,
    'kind': kind,
    if (postType != null) 'post_type': postType,
    if (boardId != null) 'board_id': boardId,
    if (threadId != null) 'thread_id': threadId,
    if (parentPostId != null) 'parent_post_id': parentPostId,
    'title': title,
    'body': body,
    'metadata': Map<String, dynamic>.from(metadata),
    if (deviceId != null) 'device_id': deviceId,
    'base_revision': baseRevision,
    if (etag != null) 'etag': etag,
    'local_version': localVersion,
    'dirty': dirty,
    'pending_delete': pendingDelete,
    if (idempotencyKey != null) 'idempotency_key': idempotencyKey,
    if (pendingPublishPayload != null)
      'pending_publish_payload': pendingPublishPayload,
    if (pendingPublishEntityType != null)
      'pending_publish_entity_type': pendingPublishEntityType,
    if (pendingPublishCreatedAt != null)
      'pending_publish_created_at': pendingPublishCreatedAt!
          .toUtc()
          .toIso8601String(),
    'publish_unknown': publishUnknown,
    if (updatedAt != null) 'updated_at': updatedAt!.toUtc().toIso8601String(),
    if (expiresAt != null) 'expires_at': expiresAt!.toUtc().toIso8601String(),
  };

  factory V3LocalDraftRecord.fromJson(Map<String, dynamic> json) {
    final rawMeta = json['metadata'];
    final rawPending = json['pending_publish_payload'];
    return V3LocalDraftRecord(
      id: (json['id'] as String).toLowerCase(),
      ownerDid: json['owner_did'] as String,
      kind: json['kind'] as String? ?? 'post',
      postType: json['post_type'] as String?,
      boardId: json['board_id'] as String?,
      threadId: json['thread_id'] as String?,
      parentPostId: json['parent_post_id'] as String?,
      title: json['title'] as String? ?? '',
      body: json['body'] as String? ?? '',
      metadata: rawMeta is Map ? Map<String, dynamic>.from(rawMeta) : const {},
      deviceId: json['device_id'] as String?,
      baseRevision: (json['base_revision'] as num?)?.toInt() ?? 0,
      etag: json['etag'] as String?,
      localVersion: (json['local_version'] as num?)?.toInt() ?? 0,
      dirty: json['dirty'] == true,
      pendingDelete: json['pending_delete'] == true,
      idempotencyKey: json['idempotency_key'] as String?,
      pendingPublishPayload: rawPending is Map
          ? Map<String, dynamic>.from(rawPending)
          : null,
      pendingPublishEntityType: json['pending_publish_entity_type'] as String?,
      pendingPublishCreatedAt: json['pending_publish_created_at'] is String
          ? DateTime.tryParse(json['pending_publish_created_at'] as String)
          : null,
      publishUnknown: json['publish_unknown'] == true,
      updatedAt: json['updated_at'] is String
          ? DateTime.tryParse(json['updated_at'] as String)
          : null,
      expiresAt: json['expires_at'] is String
          ? DateTime.tryParse(json['expires_at'] as String)
          : null,
    );
  }
}

/// V3 encrypted local draft cache keyed by account DID + draft UUID.
class V3LocalDraftStore {
  V3LocalDraftStore({ComposerDraftStore? backing})
    : _backing = backing ?? ComposerDraftStore.shared;

  static final shared = V3LocalDraftStore();
  final ComposerDraftStore _backing;

  static String draftKey(String ownerDid, String draftId) =>
      'elix.v3.draft.${base64Url.encode(utf8.encode(ownerDid))}.${draftId.toLowerCase()}';

  static String _indexKey(String ownerDid) =>
      'elix.v3.draft_index.${base64Url.encode(utf8.encode(ownerDid))}';

  Future<Map<String, dynamic>?> _read(String key) => _backing.read(key);
  Future<void> _write(String key, Map<String, dynamic> value) =>
      _backing.write(key, value);
  Future<void> _clear(String key) => _backing.clear(key);

  // Serialize the entire read-modify-write of the per-account index.
  Future<void> _mutate(String owner, Future<void> Function() action) =>
      _backing._enqueue('index-lock.${_indexKey(owner)}', action);

  Future<List<String>> _readIndex(String ownerDid) async {
    final map = await _read(_indexKey(ownerDid));
    final raw = map?['ids'];
    if (raw is! List) return <String>[];
    return raw.map((e) => e.toString().toLowerCase()).toList();
  }

  Future<void> _writeIndex(String ownerDid, List<String> ids) async {
    final unique = ids.map((e) => e.toLowerCase()).toSet().toList();
    if (unique.isEmpty) {
      await _clear(_indexKey(ownerDid));
    } else {
      await _write(_indexKey(ownerDid), {'ids': unique});
    }
  }

  Future<V3LocalDraftRecord?> read(String ownerDid, String draftId) async {
    final map = await _read(draftKey(ownerDid, draftId));
    if (map == null) return null;
    return V3LocalDraftRecord.fromJson(map);
  }

  Future<void> write(V3LocalDraftRecord record) =>
      _mutate(record.ownerDid, () async {
        final id = record.id.toLowerCase();
        final ids = await _readIndex(record.ownerDid);
        if (!ids.contains(id)) {
          ids.add(id);
          // Index first so logout can still erase the record after interruption.
          await _writeIndex(record.ownerDid, ids);
        }
        await _write(draftKey(record.ownerDid, id), record.toJson());
      });

  Future<void> delete(String ownerDid, String draftId) =>
      _mutate(ownerDid, () async {
        final id = draftId.toLowerCase();
        await _clear(draftKey(ownerDid, id));
        final ids = await _readIndex(ownerDid);
        if (ids.remove(id)) {
          await _writeIndex(ownerDid, ids);
        }
      });

  Future<List<V3LocalDraftRecord>> listForAccount(String ownerDid) async {
    await ComposerDraftStore._writes['index-lock.${_indexKey(ownerDid)}'];
    final ids = await _readIndex(ownerDid);
    final results = <V3LocalDraftRecord>[];
    for (final id in ids) {
      final rec = await read(ownerDid, id);
      if (rec != null) results.add(rec);
    }
    results.sort(
      (a, b) => (b.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0))
          .compareTo(a.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0)),
    );
    return results;
  }

  Future<List<V3LocalDraftRecord>> findForTarget(
    String ownerDid, {
    required String kind,
    String? postType,
    String? boardId,
    String? threadId,
    String? parentPostId,
  }) async {
    final all = await listForAccount(ownerDid);
    return all.where((r) {
      if (r.ownerDid != ownerDid || r.pendingDelete || r.kind != kind) {
        return false;
      }
      if (kind == 'post' && postType != null) {
        if (postType == 'thread') {
          if (r.postType != 'thread' || r.boardId != boardId) return false;
        } else if (r.postType == 'thread') {
          return false;
        }
      }
      if (kind == 'reply') {
        if (r.threadId != threadId) return false;
        if (r.parentPostId != parentPostId) {
          return false;
        }
      }
      return r.hasUserText || r.publishUnknown;
    }).toList();
  }

  Future<bool> hasUnsynced(String ownerDid) async {
    final all = await listForAccount(ownerDid);
    return all.any(
      (r) =>
          r.hasUnsyncedWork &&
          (r.hasUserText || r.pendingDelete || r.publishUnknown),
    );
  }

  Future<void> clearSyncedForAccount(String ownerDid) async {
    final all = await listForAccount(ownerDid);
    for (final rec in all) {
      if (!rec.hasUnsyncedWork) {
        await delete(ownerDid, rec.id);
      }
    }
  }

  Future<void> clearAllForAccount(String ownerDid) =>
      _mutate(ownerDid, () async {
        final ids = await _readIndex(ownerDid);
        for (final id in ids) {
          await _clear(draftKey(ownerDid, id));
        }
        await _clear(_indexKey(ownerDid));
      });
}
