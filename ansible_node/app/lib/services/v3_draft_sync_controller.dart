import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:uuid/uuid.dart';

import 'composer_draft_store.dart';
import 'v3_draft_payload_codec.dart';
import 'v3_drafts_client.dart';
import 'v3_relay_client.dart';

/// Shared state machine across App and Web (spec v0.3 §6.1).
enum V3DraftSyncState {
  idle,
  restoring,
  editing,
  saving,
  saved,
  offline,
  saveFailed,
  authRequired,
  locked,
  undecryptable,
  conflict,
  publishing,
  publishUnknown,
  publishFailed,
  published,
  discarding,
  discarded,
}

typedef V3PublishCallback = Future<V3ContentReceipt> Function({
  required String entityType,
  required Map<String, dynamic> payload,
  required String idempotencyKey,
  String? draftId,
  int? draftRevision,
});

/// Shared ChangeNotifier implementing the V3 E2EE draft sync state machine.
class V3DraftSyncController extends ChangeNotifier {
  V3DraftSyncController({
    required this.kind,
    required this.accountDidProvider,
    required this.sessionTokenProvider,
    required this.serverSyncEnabledProvider,
    required V3DraftsClient draftsClient,
    required V3LocalDraftStore localStore,
    required DraftPayloadCodec codec,
    V3DraftKeyStore? keyStore,
    this.initialPostType,
    this.initialBoardId,
    this.initialThreadId,
    this.initialParentPostId,
    this.deviceId,
    void Function(V3DraftsException error)? onSyncBlocked,
    DateTime Function()? now,
    Random? random,
    Uuid? uuid,
    bool attachLifecycleListener = true,
  }) : _draftsClient = draftsClient,
       _localStore = localStore,
       _codec = codec,
       _keyStore = keyStore ?? V3DraftKeyStore.shared,
       _now = now ?? (() => DateTime.now().toUtc()),
       _onSyncBlocked = onSyncBlocked,
       _random = random ?? Random(),
       _uuid = uuid ?? const Uuid() {
    _ownerDid = accountDidProvider() ?? _guestOwnerKey;
    _draftId = _uuid.v4().toLowerCase();
    _plaintext = V3DraftPlaintext(
      postType: kind == V3DraftKind.post ? initialPostType : null,
      boardId: initialBoardId,
      threadId: kind == V3DraftKind.reply ? initialThreadId : null,
      parentPostId: kind == V3DraftKind.reply ? initialParentPostId : null,
      deviceId: deviceId,
    );
    if (attachLifecycleListener) {
      try {
        _lifecycleListener = AppLifecycleListener(
          onInactive: _onBackgroundLifecycle,
          onHide: _onBackgroundLifecycle,
          onPause: _onBackgroundLifecycle,
        );
      } catch (_) {
        // WidgetsBinding may not be initialized in pure unit tests.
      }
    }
  }

  static const Duration localDebounce = Duration(milliseconds: 350);
  static const Duration serverDebounce = Duration(milliseconds: 1500);
  static const Duration serverMaxWait = Duration(seconds: 10);
  static const int maxAutoRetries = 5;
  static const int maxPublishAutoRetries = 2;
  static const Duration maxIdempotencyAge = Duration(hours: 72);
  static const int maxBodyCodePoints = 50000;
  static const int maxTitleCodePoints = 500;

  final V3DraftKind kind;
  final String? Function() accountDidProvider;
  final String? Function() sessionTokenProvider;
  final bool Function() serverSyncEnabledProvider;
  final V3DraftsClient _draftsClient;
  final V3LocalDraftStore _localStore;
  final DraftPayloadCodec _codec;
  final V3DraftKeyStore _keyStore;
  void Function(V3DraftsException error)? _onSyncBlocked;
  Future<bool> Function()? _onAccountRetry;
  bool _syncBlocked = false;

  void setAccountCallbacks({
    required void Function(V3DraftsException error) onBlocked,
    required Future<bool> Function() onRetry,
  }) {
    _onSyncBlocked = onBlocked;
    _onAccountRetry = onRetry;
  }

  final String? initialPostType;
  final String? initialBoardId;
  final String? initialThreadId;
  final String? initialParentPostId;
  final String? deviceId;
  final DateTime Function() _now;
  final Random _random;
  final Uuid _uuid;

  late final String _guestOwnerKey = 'guest:${_uuid.v4().toLowerCase()}';
  AppLifecycleListener? _lifecycleListener;

  V3DraftSyncState _state = V3DraftSyncState.idle;
  V3DraftSyncState get state => _state;

  bool _localPersisted = true;
  bool get localPersisted => _localPersisted;

  bool _disposed = false;
  bool _composing = false;
  bool _inFlightPut = false;
  Completer<void>? _putCompleter;
  bool _dirty = false;
  int _baseRevision = 0;
  String? _etag;
  int _localVersion = 0;
  int _consecutiveFailures = 0;

  late String _ownerDid;
  late String _draftId;
  late V3DraftPlaintext _plaintext;

  String? _idempotencyKey;
  Map<String, dynamic>? _pendingPublishPayload;
  String? _pendingPublishEntityType;
  DateTime? _pendingPublishCreatedAt;
  bool _publishHadDraftConflict = false;

  String? _errorCode;
  String? _errorDetail;
  V3ServerDraft? _conflictServerDraft;
  V3DraftPlaintext? _conflictServerPlaintext;
  String? _publishedEntityType;
  String? _publishedEntityId;
  bool _isNearSizeLimit = false;
  V3DraftEnvelope? _frozenEnvelope;
  int? _frozenEnvelopeVersion;

  Timer? _localTimer;
  Timer? _serverTimer;
  Timer? _maxWaitTimer;
  Timer? _retryTimer;

  String get ownerDid => _ownerDid;
  String get draftId => _draftId;
  V3DraftPlaintext get plaintext => _plaintext;
  int get baseRevision => _baseRevision;
  int get localVersion => _localVersion;
  bool get isDirty => _dirty;
  String? get idempotencyKey => _idempotencyKey;
  String? get errorCode => _errorCode;
  String? get errorDetail => _errorDetail;
  V3ServerDraft? get conflictServerDraft => _conflictServerDraft;
  V3DraftPlaintext? get conflictServerPlaintext => _conflictServerPlaintext;
  String? get publishedEntityType => _publishedEntityType;
  String? get publishedEntityId => _publishedEntityId;
  bool get isNearSizeLimit => _isNearSizeLimit;
  bool get publishHadDraftConflict => _publishHadDraftConflict;
  bool get isPrivateDraft => _plaintext.isPrivate;
  bool get isLockedForPublish =>
      _state == V3DraftSyncState.publishing ||
      _state == V3DraftSyncState.publishUnknown;

  bool get isServerSyncActive {
    final did = accountDidProvider();
    final token = sessionTokenProvider();
    return serverSyncEnabledProvider() &&
        did != null &&
        did == _ownerDid &&
        token != null &&
        token.isNotEmpty &&
        !_syncBlocked &&
        !isPrivateDraft;
  }

  void _onBackgroundLifecycle() {
    unawaited(flush());
  }

  void _setState(
    V3DraftSyncState next, {
    String? errorCode,
    String? errorDetail,
    bool clearError = false,
  }) {
    if (_disposed) return;
    _state = next;
    if (clearError) {
      _errorCode = null;
      _errorDetail = null;
    } else {
      if (errorCode != null) _errorCode = errorCode;
      if (errorDetail != null) _errorDetail = errorDetail;
    }
    notifyListeners();
  }

  bool _isCurrentAccount(String capturedOwner) {
    final current = accountDidProvider();
    if (capturedOwner.startsWith('guest:')) {
      return current == null || capturedOwner == _ownerDid;
    }
    return current == capturedOwner && _ownerDid == capturedOwner;
  }

  /// Restores the latest matching draft: local encrypted cache first, then server.
  /// Returns the restored plaintext if a non-empty draft was found.
  Future<V3DraftPlaintext?> restore() async {
    if (_disposed) return null;
    final capturedOwner = _ownerDid;
    if (capturedOwner.startsWith('guest:')) return null;
    final version = _localVersion;
    _setState(V3DraftSyncState.restoring, clearError: true);

    V3LocalDraftRecord? local;
    try {
      final matches = await _localStore.findForTarget(
        capturedOwner,
        kind: kind.wire,
        postType: initialPostType,
        boardId: initialBoardId,
        threadId: initialThreadId,
        parentPostId: initialParentPostId,
      );
      if (matches.isNotEmpty) {
        local = matches.first;
      }
    } catch (_) {
      _localPersisted = false;
    }

    if (_disposed ||
        !_isCurrentAccount(capturedOwner) ||
        version != _localVersion ||
        _state != V3DraftSyncState.restoring) {
      return null;
    }

    if (local != null) {
      _applyLocalRecord(local);
      if (local.publishUnknown) {
        _setState(V3DraftSyncState.publishUnknown);
        return _plaintext;
      }
    }

    if (isServerSyncActive) {
      try {
        await _reconcileWithServer(capturedOwner, local);
      } catch (_) {
        if (!_disposed && _isCurrentAccount(capturedOwner)) {
          _setState(
            V3DraftSyncState.saveFailed,
            errorCode: 'draft_restore_failed',
          );
        }
      }
    } else if (local != null) {
      _setState(V3DraftSyncState.saved, clearError: true);
    } else {
      _setState(V3DraftSyncState.idle, clearError: true);
    }

    if (!_disposed &&
        local != null &&
        isServerSyncActive &&
        _dirty &&
        _serverTimer?.isActive != true &&
        const {
          V3DraftSyncState.saved,
          V3DraftSyncState.editing,
        }.contains(_state)) {
      onAccountSyncAvailable();
    }
    return _plaintext.hasUserText ? _plaintext : null;
  }

  void _applyLocalRecord(V3LocalDraftRecord rec) {
    _draftId = rec.id;
    _baseRevision = rec.baseRevision;
    _etag = rec.etag;
    _localVersion = rec.localVersion;
    _dirty = rec.dirty;
    _idempotencyKey = rec.idempotencyKey;
    _pendingPublishPayload = rec.pendingPublishPayload;
    _pendingPublishEntityType = rec.pendingPublishEntityType;
    _pendingPublishCreatedAt = rec.pendingPublishCreatedAt;
    _plaintext = V3DraftPlaintext(
      postType: rec.postType,
      boardId: rec.boardId,
      threadId: rec.threadId,
      parentPostId: rec.parentPostId,
      title: rec.title,
      body: rec.body,
      metadata: Map<String, dynamic>.from(rec.metadata),
      clientUpdatedAt: rec.updatedAt,
      deviceId: rec.deviceId ?? deviceId,
    );
  }

  Future<void> _reconcileWithServer(
    String capturedOwner,
    V3LocalDraftRecord? local,
  ) async {
    final token = sessionTokenProvider();
    if (token == null || token.isEmpty) return;

    final hasLocalKey = await _codec.hasKey(capturedOwner);
    if (!hasLocalKey) {
      try {
        final keyState = await _draftsClient.getDraftKeys(sessionToken: token);
        if (_disposed || !_isCurrentAccount(capturedOwner)) return;
        if (keyState.generation > 0 && keyState.keyId != null) {
          // Account has a DK on server that this device hasn't unwrapped yet.
          _setState(V3DraftSyncState.locked, clearError: true);
          return;
        }
        // First-time setup on this device: generate a local DK.
        await _keyStore.ensure(capturedOwner);
      } on V3DraftsException catch (e) {
        if (_disposed || !_isCurrentAccount(capturedOwner)) return;
        _handleDraftsException(e, allowRetry: false);
        return;
      } catch (_) {
        if (_disposed || !_isCurrentAccount(capturedOwner)) return;
        _setState(
          local != null ? V3DraftSyncState.offline : V3DraftSyncState.idle,
        );
        return;
      }
    }

    try {
      final page = await _draftsClient.listDrafts(
        sessionToken: token,
        limit: 50,
      );
      if (_disposed || !_isCurrentAccount(capturedOwner)) return;

      V3ServerDraft? matchedServer;
      V3DraftPlaintext? matchedPlain;

      for (final srv in page.drafts) {
        if (srv.kind != kind) continue;
        try {
          final plain = await _codec.decode(
            accountDid: capturedOwner,
            draftId: srv.id,
            kind: srv.kind,
            envelope: srv.envelope,
          );
          if (_disposed ||
              !_isCurrentAccount(capturedOwner) ||
              _state != V3DraftSyncState.restoring) {
            return;
          }
          if (local != null && srv.id != local.id) continue;
          final targetMatch = kind == V3DraftKind.post
              ? (initialPostType == 'thread'
                    ? plain.postType == 'thread' &&
                          plain.boardId == initialBoardId
                    : plain.postType != 'thread')
              : plain.threadId == initialThreadId &&
                    plain.parentPostId == initialParentPostId;
          if (targetMatch) {
            matchedServer = srv;
            matchedPlain = plain;
            break;
          }
        } on V3DraftCodecException catch (ce) {
          if (local != null && srv.id == local.id) {
            if (ce.code == V3DraftCodecError.missingKey) {
              _setState(V3DraftSyncState.locked, errorCode: 'missing_key');
            } else {
              _setState(
                V3DraftSyncState.undecryptable,
                errorCode: ce.code.name,
              );
            }
            return;
          }
        }
      }

      if (_disposed || !_isCurrentAccount(capturedOwner)) return;

      if (matchedServer == null || matchedPlain == null) {
        if (local != null) {
          if (local.dirty) {
            _setState(V3DraftSyncState.editing, clearError: true);
            _scheduleServerSync();
          } else {
            _setState(V3DraftSyncState.saved, clearError: true);
          }
        } else {
          _setState(V3DraftSyncState.idle, clearError: true);
        }
        return;
      }

      if (local == null) {
        _draftId = matchedServer.id;
        _baseRevision = matchedServer.revision;
        _etag = matchedServer.etag;
        _plaintext = matchedPlain;
        _dirty = false;
        await _persistLocal();
        _setState(V3DraftSyncState.saved, clearError: true);
        return;
      }

      final sameContent = _samePlaintext(_plaintext, matchedPlain);
      if (sameContent) {
        _baseRevision = matchedServer.revision;
        _etag = matchedServer.etag;
        _dirty = false;
        await _persistLocal();
        _setState(V3DraftSyncState.saved, clearError: true);
      } else if (!local.dirty && matchedServer.revision > local.baseRevision) {
        _baseRevision = matchedServer.revision;
        _etag = matchedServer.etag;
        _plaintext = matchedPlain;
        _dirty = false;
        await _persistLocal();
        _setState(V3DraftSyncState.saved, clearError: true);
      } else if (local.dirty && matchedServer.revision == local.baseRevision) {
        _setState(V3DraftSyncState.editing, clearError: true);
        _scheduleServerSync();
      } else {
        _conflictServerDraft = matchedServer;
        _conflictServerPlaintext = matchedPlain;
        _setState(
          V3DraftSyncState.conflict,
          errorCode: 'draft_revision_conflict',
        );
      }
    } on V3DraftsException catch (e) {
      if (_disposed || !_isCurrentAccount(capturedOwner)) return;
      _handleDraftsException(e, allowRetry: false);
    } catch (_) {
      if (_disposed || !_isCurrentAccount(capturedOwner)) return;
      _setState(V3DraftSyncState.offline);
    }
  }

  /// Records an edit from the composer UI. Preserves all unknown metadata keys.
  void update({
    String? title,
    String? body,
    String? postType,
    String? boardId,
    bool clearBoardId = false,
    Map<String, dynamic>? metadataPatch,
  }) {
    if (_disposed || isLockedForPublish) return;
    final currentDid = accountDidProvider();
    if (!isGuest && currentDid != _ownerDid) {
      // Account switched mid-session: refuse to mutate or sync.
      _cancelTimers();
      _setState(V3DraftSyncState.authRequired, errorCode: 'account_changed');
      return;
    }

    final mergedMeta = Map<String, dynamic>.from(_plaintext.metadata);
    if (metadataPatch != null) {
      mergedMeta.addAll(metadataPatch);
    }

    final next = _plaintext.copyWith(
      title: title,
      body: body,
      postType: kind == V3DraftKind.post ? postType : null,
      boardId: boardId,
      clearBoardId: clearBoardId,
      metadata: mergedMeta,
      clientUpdatedAt: _now(),
      deviceId: deviceId,
    );

    if (_samePlaintext(_plaintext, next)) return;

    // If a previous publish failed deterministically and user edited content,
    // rotate Idempotency-Key for the next publish attempt.
    if (_idempotencyKey != null) {
      _idempotencyKey = null;
      _pendingPublishPayload = null;
      _pendingPublishEntityType = null;
      _pendingPublishCreatedAt = null;
    }

    _plaintext = next;
    _localVersion++;
    _dirty = true;
    _frozenEnvelope = null;
    _frozenEnvelopeVersion = null;
    _consecutiveFailures = 0;

    _checkPlaintextSize();

    if (_state != V3DraftSyncState.conflict &&
        _state != V3DraftSyncState.locked &&
        _state != V3DraftSyncState.undecryptable) {
      _setState(V3DraftSyncState.editing, clearError: true);
    } else {
      notifyListeners();
    }

    _localTimer?.cancel();
    _localTimer = Timer(localDebounce, () {
      unawaited(_persistLocal());
    });

    if (isServerSyncActive &&
        _state != V3DraftSyncState.conflict &&
        _state != V3DraftSyncState.locked &&
        _state != V3DraftSyncState.undecryptable &&
        !_composing &&
        _plaintext.hasUserText) {
      _scheduleServerSync();
    }
  }

  /// Called when IME composition starts/ends; defers server PUT while composing.
  void setComposing(bool composing) {
    if (_composing == composing) return;
    _composing = composing;
    if (!_composing && _dirty && isServerSyncActive && _plaintext.hasUserText) {
      _scheduleServerSync();
    }
  }

  void _checkPlaintextSize() {
    final jsonBytes = utf8.encode(jsonEncode(_plaintext.toJson())).length;
    _isNearSizeLimit =
        jsonBytes >= (E2eDraftPayloadCodec.maxPlaintextBytes * 0.9);
    if (_plaintext.title.runes.length > maxTitleCodePoints ||
        _plaintext.body.runes.length > maxBodyCodePoints ||
        jsonBytes > E2eDraftPayloadCodec.maxPlaintextBytes) {
      _errorCode = 'draft_too_large';
    } else if (_errorCode == 'draft_too_large') {
      _errorCode = null;
    }
  }

  void _scheduleServerSync() {
    _retryTimer?.cancel();
    _serverTimer?.cancel();
    _serverTimer = Timer(serverDebounce, () {
      _maxWaitTimer?.cancel();
      _maxWaitTimer = null;
      unawaited(_syncToServer());
    });
    _maxWaitTimer ??= Timer(serverMaxWait, () {
      _serverTimer?.cancel();
      _maxWaitTimer = null;
      unawaited(_syncToServer());
    });
  }

  bool get isGuest => _ownerDid.startsWith('guest:');

  void claimGuestDraft() {
    final did = accountDidProvider();
    if (!isGuest || did == null) return;
    _ownerDid = did;
    if (_dirty) unawaited(_persistLocal());
  }

  Future<bool> _persistLocal() async {
    if (_disposed ||
        isGuest ||
        !_isCurrentAccount(_ownerDid) ||
        _state == V3DraftSyncState.published ||
        _state == V3DraftSyncState.discarded ||
        _state == V3DraftSyncState.discarding) {
      return false;
    }
    try {
      if (!_plaintext.hasUserText &&
          _baseRevision == 0 &&
          _state != V3DraftSyncState.publishUnknown) {
        await _localStore.delete(_ownerDid, _draftId);
      } else {
        await _localStore.write(_toLocalRecord());
      }
      final recovered = !_localPersisted;
      _localPersisted = true;
      if (recovered && !_disposed) notifyListeners();
      return true;
    } catch (_) {
      _localPersisted = false;
      if (!_disposed) notifyListeners();
      return false;
    }
  }

  V3LocalDraftRecord _toLocalRecord() => V3LocalDraftRecord(
    id: _draftId,
    ownerDid: _ownerDid,
    kind: kind.wire,
    postType: _plaintext.postType,
    boardId: _plaintext.boardId,
    threadId: _plaintext.threadId,
    parentPostId: _plaintext.parentPostId,
    title: _plaintext.title,
    body: _plaintext.body,
    metadata: Map<String, dynamic>.from(_plaintext.metadata),
    deviceId: _plaintext.deviceId ?? deviceId,
    baseRevision: _baseRevision,
    etag: _etag,
    localVersion: _localVersion,
    dirty: _dirty,
    idempotencyKey: _idempotencyKey,
    pendingPublishPayload: _pendingPublishPayload,
    pendingPublishEntityType: _pendingPublishEntityType,
    pendingPublishCreatedAt: _pendingPublishCreatedAt,
    publishUnknown: isLockedForPublish,
    updatedAt: _plaintext.clientUpdatedAt ?? _now(),
  );

  /// Immediately flushes local cache and (if active) triggers a server PUT.
  /// Never publishes the post.
  Future<void> flush() async {
    if (_disposed ||
        _state == V3DraftSyncState.restoring ||
        _state == V3DraftSyncState.idle) {
      return;
    }
    _localTimer?.cancel();
    _serverTimer?.cancel();
    _maxWaitTimer?.cancel();
    _maxWaitTimer = null;
    await _persistLocal();
    if (_dirty &&
        isServerSyncActive &&
        _plaintext.hasUserText &&
        _state != V3DraftSyncState.conflict &&
        _state != V3DraftSyncState.locked &&
        _state != V3DraftSyncState.undecryptable &&
        !isLockedForPublish) {
      await _syncToServer();
    }
  }

  /// Manual retry invoked by UI "Retry" button.
  Future<void> retrySync() async {
    _consecutiveFailures = 0;
    _syncBlocked = false;
    if (!isServerSyncActive &&
        !isGuest &&
        !isPrivateDraft &&
        _onAccountRetry != null) {
      await _onAccountRetry!();
      if (_disposed) return;
    }
    _retryTimer?.cancel();
    await _persistLocal();
    if (isServerSyncActive &&
        _state != V3DraftSyncState.conflict &&
        _state != V3DraftSyncState.locked &&
        _state != V3DraftSyncState.undecryptable &&
        !isLockedForPublish) {
      await _syncToServer();
    } else if (!_disposed) {
      notifyListeners();
    }
  }

  /// Called when account-level sync becomes available after the composer opened.
  void onAccountSyncAvailable() {
    if (_disposed || !isServerSyncActive) return;
    if (_dirty &&
        _plaintext.hasUserText &&
        !_composing &&
        !isLockedForPublish &&
        const {
          V3DraftSyncState.idle,
          V3DraftSyncState.editing,
          V3DraftSyncState.saved,
          V3DraftSyncState.offline,
        }.contains(_state)) {
      _scheduleServerSync();
    }
    notifyListeners();
  }

  /// Pauses uploads while the user turns off account sync.
  Future<void> prepareForSyncDisable() async {
    if (_disposed || isGuest || !_isCurrentAccount(_ownerDid)) return;
    _cancelTimers();
    _syncBlocked = true;
    if (_inFlightPut) await _putCompleter?.future;
    await _persistLocal();
  }

  /// The server copy was deleted; keep the local encrypted copy for later sync.
  Future<void> onAccountSyncDisabled() async {
    if (_disposed || isGuest || !_isCurrentAccount(_ownerDid)) return;
    _cancelTimers();
    _syncBlocked = false;
    if (_state == V3DraftSyncState.published ||
        _state == V3DraftSyncState.discarded) {
      return;
    }
    _baseRevision = 0;
    _etag = null;
    _frozenEnvelope = null;
    _frozenEnvelopeVersion = null;
    _conflictServerDraft = null;
    _conflictServerPlaintext = null;
    _dirty = _plaintext.hasUserText;
    await _persistLocal();
    if (!isLockedForPublish) {
      _setState(
        _plaintext.hasUserText ? V3DraftSyncState.saved : V3DraftSyncState.idle,
        clearError: true,
      );
    }
  }

  /// Unblocks a controller after the user manually re-enables or retries sync.
  void clearSyncBlock() {
    if (_disposed) return;
    _syncBlocked = false;
    if (_state == V3DraftSyncState.locked ||
        _state == V3DraftSyncState.undecryptable) {
      if (isServerSyncActive) {
        _setState(
          _plaintext.hasUserText
              ? V3DraftSyncState.editing
              : V3DraftSyncState.idle,
          clearError: true,
        );
      }
    }
    if (_state == V3DraftSyncState.saveFailed && isServerSyncActive) {
      _setState(V3DraftSyncState.editing, clearError: true);
    }
    onAccountSyncAvailable();
  }

  Future<void> _syncToServer() async {
    if (_disposed || !isServerSyncActive || _composing) return;
    if (!_plaintext.hasUserText && _baseRevision == 0) return;
    if (_errorCode == 'draft_too_large') {
      _setState(V3DraftSyncState.saveFailed, errorCode: 'draft_too_large');
      return;
    }
    if (_inFlightPut) {
      // Wait for current PUT; it will re-check _localVersion when finished.
      await _putCompleter?.future;
      return;
    }

    final capturedOwner = _ownerDid;
    final capturedDraftId = _draftId;
    final capturedVersion = _localVersion;
    final capturedBaseRev = _baseRevision;
    final token = sessionTokenProvider();
    if (token == null || token.isEmpty) {
      _setState(
        V3DraftSyncState.authRequired,
        errorCode: 'invalid_hosted_session',
      );
      return;
    }

    _inFlightPut = true;
    _putCompleter = Completer<void>();
    _setState(V3DraftSyncState.saving, clearError: true);

    try {
      // Reuse frozen envelope snapshot on retries so nonce + ct stay identical.
      V3DraftEnvelope envelope;
      if (_frozenEnvelope != null &&
          _frozenEnvelopeVersion == capturedVersion) {
        envelope = _frozenEnvelope!;
      } else {
        if (!await _codec.hasKey(capturedOwner)) {
          final keyState = await _draftsClient.getDraftKeys(
            sessionToken: token,
          );
          if (_disposed || !_isCurrentAccount(capturedOwner)) return;
          if (keyState.generation > 0 && keyState.keyId != null) {
            _setState(V3DraftSyncState.locked, errorCode: 'missing_key');
            return;
          }
          await _keyStore.ensure(capturedOwner);
        }
        envelope = await _codec.encode(
          accountDid: capturedOwner,
          draftId: capturedDraftId,
          kind: kind,
          plaintext: _plaintext,
        );
        _frozenEnvelope = envelope;
        _frozenEnvelopeVersion = capturedVersion;
      }

      final saved = await _draftsClient.putDraft(
        sessionToken: token,
        draftId: capturedDraftId,
        kind: kind,
        envelope: envelope,
        expectedAuthorDid: capturedOwner,
        baseRevision: capturedBaseRev,
      );

      if (_disposed ||
          !_isCurrentAccount(capturedOwner) ||
          _draftId != capturedDraftId) {
        return;
      }

      _baseRevision = saved.revision;
      _etag = saved.etag;
      _consecutiveFailures = 0;
      _frozenEnvelope = null;
      _frozenEnvelopeVersion = null;

      if (_localVersion == capturedVersion) {
        _dirty = false;
        await _persistLocal();
        _setState(V3DraftSyncState.saved, clearError: true);
      } else {
        // Newer edits arrived while PUT was in-flight: keep dirty and follow up.
        await _persistLocal();
        _setState(V3DraftSyncState.editing, clearError: true);
        _scheduleServerSync();
      }
    } on V3DraftCodecException catch (ce) {
      if (_disposed || !_isCurrentAccount(capturedOwner)) return;
      if (ce.code == V3DraftCodecError.plaintextTooLarge) {
        _setState(V3DraftSyncState.saveFailed, errorCode: 'draft_too_large');
      } else if (ce.code == V3DraftCodecError.missingKey) {
        _setState(V3DraftSyncState.locked, errorCode: 'missing_key');
      } else {
        _setState(V3DraftSyncState.undecryptable, errorCode: ce.code.name);
      }
    } on V3DraftsException catch (e) {
      if (_disposed ||
          !_isCurrentAccount(capturedOwner) ||
          _draftId != capturedDraftId) {
        return;
      }
      _handleDraftsException(e, allowRetry: true);
    } catch (_) {
      if (_disposed ||
          !_isCurrentAccount(capturedOwner) ||
          _draftId != capturedDraftId) {
        return;
      }
      _scheduleRetry(offline: true);
    } finally {
      _inFlightPut = false;
      final completer = _putCompleter;
      _putCompleter = null;
      if (completer != null && !completer.isCompleted) {
        completer.complete();
      }
    }
  }

  void _handleDraftsException(V3DraftsException e, {required bool allowRetry}) {
    if (e.isAccountChanged) {
      _cancelTimers();
      _setState(V3DraftSyncState.authRequired, errorCode: 'account_changed');
      return;
    }
    if (e.isUnauthorized) {
      _cancelTimers();
      _setState(
        V3DraftSyncState.authRequired,
        errorCode: 'invalid_hosted_session',
      );
      return;
    }
    if (e.isMissingScope) {
      _cancelTimers();
      _setState(
        V3DraftSyncState.authRequired,
        errorCode: 'missing_required_scope',
      );
      return;
    }
    if (e.isInvalidOrigin) {
      // Keep local copy, never auto-retry, surface as saveFailed (spec v0.3 §6.2).
      _cancelTimers();
      _setState(V3DraftSyncState.saveFailed, errorCode: 'invalid_origin');
      return;
    }
    if (e.isSyncNotEnabled || e.statusCode == 403 || e.statusCode == 404) {
      if (e.statusCode == 404 && e.error == 'draft_not_found') {
        _cancelTimers();
        _setState(V3DraftSyncState.saveFailed, errorCode: e.error);
        return;
      }
      _syncBlocked = true;
      _cancelTimers();
      unawaited(_persistLocal());
      _setState(V3DraftSyncState.saveFailed, errorCode: e.error);
      _onSyncBlocked?.call(e);
      return;
    }
    if (e.isRevisionConflict || e.isBaseRevisionRequired) {
      _cancelTimers();
      _conflictServerDraft = e.serverDraft;
      unawaited(_decodeConflictAndNotify(e.serverDraft, e.error));
      return;
    }
    if (e.isKeyGenerationConflict) {
      _cancelTimers();
      _setState(
        V3DraftSyncState.undecryptable,
        errorCode: 'draft_key_generation_conflict',
      );
      return;
    }
    if (e.isPublished) {
      _cancelTimers();
      _publishedEntityType = e.publishedEntityType;
      _publishedEntityId = e.publishedEntityId;
      _setState(V3DraftSyncState.published, errorCode: 'draft_published');
      return;
    }
    if (e.isDeleted) {
      _cancelTimers();
      _setState(V3DraftSyncState.discarded, errorCode: 'draft_deleted');
      return;
    }
    if (e.isTooLarge || e.isLimitReached || e.isUpgradeRequired) {
      _cancelTimers();
      _setState(V3DraftSyncState.saveFailed, errorCode: e.error);
      return;
    }
    if (e.isRateLimited || e.isRetryableServerError) {
      if (allowRetry) {
        _scheduleRetry(
          offline: false,
          retryAfter: e.retryAfter,
          errorCode: e.error,
        );
      } else {
        _setState(V3DraftSyncState.saveFailed, errorCode: e.error);
      }
      return;
    }
    _cancelTimers();
    _setState(V3DraftSyncState.saveFailed, errorCode: e.error);
  }

  Future<void> _decodeConflictAndNotify(
    V3ServerDraft? serverDraft,
    String code,
  ) async {
    _conflictServerPlaintext = null;
    if (serverDraft != null) {
      try {
        _conflictServerPlaintext = await _codec.decode(
          accountDid: _ownerDid,
          draftId: serverDraft.id,
          kind: serverDraft.kind,
          envelope: serverDraft.envelope,
        );
      } on V3DraftCodecException {
        _conflictServerPlaintext = null;
      }
    }
    if (!_disposed) {
      _setState(V3DraftSyncState.conflict, errorCode: code);
    }
  }

  /// Exponential backoff starting at 2s, doubling, capped at 60s, with +-20% jitter.
  /// Stops auto-retry after 5 consecutive failures and switches to manual retry.
  @visibleForTesting
  Duration computeBackoffDelay(int failureCount, {Duration? retryAfter}) {
    if (retryAfter != null) {
      return retryAfter;
    }
    final expSeconds = min(60, 2 * (1 << (failureCount - 1).clamp(0, 6)));
    final jitterFactor = 0.8 + (_random.nextDouble() * 0.4); // 0.8..1.2
    return Duration(milliseconds: (expSeconds * 1000 * jitterFactor).round());
  }

  void _scheduleRetry({
    required bool offline,
    Duration? retryAfter,
    String? errorCode,
  }) {
    _consecutiveFailures++;
    _retryTimer?.cancel();
    if (_consecutiveFailures >= maxAutoRetries) {
      _setState(
        offline ? V3DraftSyncState.offline : V3DraftSyncState.saveFailed,
        errorCode: errorCode ?? (offline ? 'offline' : 'retry_exhausted'),
      );
      return;
    }
    final delay = computeBackoffDelay(
      _consecutiveFailures,
      retryAfter: retryAfter,
    );
    _setState(
      offline ? V3DraftSyncState.offline : V3DraftSyncState.saveFailed,
      errorCode: errorCode,
    );
    _retryTimer = Timer(delay, () {
      unawaited(_syncToServer());
    });
  }

  /// Default 409 conflict resolution (spec v0.3 §6.2): keep server draft intact
  /// and save the local copy under a brand-new draft UUID.
  Future<void> resolveConflictKeepBoth() async {
    if (_disposed) return;
    final oldId = _draftId;
    _conflictServerDraft = null;
    _conflictServerPlaintext = null;
    _draftId = _uuid.v4().toLowerCase();
    _baseRevision = 0;
    _etag = null;
    _dirty = true;
    _frozenEnvelope = null;
    _frozenEnvelopeVersion = null;
    _localVersion++;
    await _localStore.delete(_ownerDid, oldId);
    await _persistLocal();
    _setState(V3DraftSyncState.editing, clearError: true);
    if (isServerSyncActive) {
      await _syncToServer();
    }
  }

  /// Replaces local draft with the server version from the 409 conflict.
  Future<void> resolveConflictUseServer() async {
    if (_disposed || _conflictServerDraft == null) return;
    final srv = _conflictServerDraft!;
    final plain = _conflictServerPlaintext;
    if (plain == null) {
      _setState(V3DraftSyncState.undecryptable, errorCode: 'decryption_failed');
      return;
    }
    _baseRevision = srv.revision;
    _etag = srv.etag;
    _plaintext = plain;
    _dirty = false;
    _frozenEnvelope = null;
    _frozenEnvelopeVersion = null;
    _conflictServerDraft = null;
    _conflictServerPlaintext = null;
    _localVersion++;
    await _persistLocal();
    _setState(V3DraftSyncState.saved, clearError: true);
  }

  /// Keeps local edits and overwrites server using the server's current revision.
  Future<void> resolveConflictKeepLocal() async {
    if (_disposed || _conflictServerDraft == null) return;
    _baseRevision = _conflictServerDraft!.revision;
    _etag = _conflictServerDraft!.etag;
    _conflictServerDraft = null;
    _conflictServerPlaintext = null;
    _dirty = true;
    _frozenEnvelope = null;
    _frozenEnvelopeVersion = null;
    await _persistLocal();
    _setState(V3DraftSyncState.editing, clearError: true);
    if (isServerSyncActive) {
      await _syncToServer();
    }
  }

  /// Saves current local plaintext as a brand-new draft (used after 410 / undecryptable).
  Future<void> saveAsNewDraft() => resolveConflictKeepBoth();

  /// User opts to stay local-only when device is locked.
  void continueLocalOnly() {
    _setState(V3DraftSyncState.editing, clearError: true);
  }

  // Keep the previous key until the server acknowledges this exact replacement.
  Future<void> resetDraftKey({required int expectedGeneration}) async {
    if (!isServerSyncActive || _disposed) {
      throw StateError('draft_sync_inactive');
    }
    final owner = _ownerDid;
    final next = _keyStore.generate(generation: expectedGeneration + 1);
    final confirmed = await _draftsClient.resetDraftKeys(
      sessionToken: sessionTokenProvider()!,
      expectedAuthorDid: owner,
      expectedGeneration: expectedGeneration,
      newKeyId: next.keyId,
      envelopes: const [],
    );
    if (confirmed.keyId != next.keyId ||
        confirmed.generation != next.generation) {
      throw StateError('draft_key_reset_not_confirmed');
    }
    await _keyStore.save(owner, next);
    if (_disposed || !_isCurrentAccount(owner)) return;
    _baseRevision = 0;
    _etag = null;
    _frozenEnvelope = null;
    _frozenEnvelopeVersion = null;
    _dirty = _plaintext.hasUserText;
    _setState(V3DraftSyncState.editing, clearError: true);
    await flush();
  }

  /// Publishes with a persistent Idempotency-Key + optional draft_id/draft_revision.
  /// Handles transient retries, publishUnknown lock, and never auto-rotates on 422 reused.
  Future<V3ContentReceipt?> publish({
    required String entityType,
    required Map<String, dynamic> payload,
    required V3PublishCallback submit,
  }) async {
    if (_disposed || _state == V3DraftSyncState.publishing) return null;
    final owner = _ownerDid;
    void checkOwner() {
      if (_disposed || isGuest || accountDidProvider() != owner) {
        throw const V3RelayException(statusCode: 409, error: 'account_changed');
      }
    }

    checkOwner();
    _cancelTimers();
    if (_inFlightPut) {
      await _putCompleter?.future;
    }

    // Check 72h age cap on existing publishUnknown key.
    if (_state == V3DraftSyncState.publishUnknown &&
        _pendingPublishCreatedAt != null &&
        _now().difference(_pendingPublishCreatedAt!) >= maxIdempotencyAge) {
      _setState(
        V3DraftSyncState.publishFailed,
        errorCode: 'idempotency_window_expired',
      );
      return null;
    }

    final effectiveKey = _idempotencyKey ?? _uuid.v4().toLowerCase();
    final effectivePayload =
        _state == V3DraftSyncState.publishUnknown &&
            _pendingPublishPayload != null
        ? _pendingPublishPayload!
        : Map<String, dynamic>.from(payload);
    final effectiveEntityType =
        _state == V3DraftSyncState.publishUnknown &&
            _pendingPublishEntityType != null
        ? _pendingPublishEntityType!
        : entityType;

    _idempotencyKey = effectiveKey;
    _pendingPublishPayload = effectivePayload;
    _pendingPublishEntityType = effectiveEntityType;
    _pendingPublishCreatedAt ??= _now();
    _setState(V3DraftSyncState.publishing, clearError: true);
    await _persistLocal();

    final includeDraft = isServerSyncActive && _baseRevision > 0;
    for (var attempt = 0; attempt <= maxPublishAutoRetries; attempt++) {
      checkOwner();
      try {
        final receipt = await submit(
          entityType: effectiveEntityType,
          payload: effectivePayload,
          idempotencyKey: effectiveKey,
          draftId: includeDraft ? _draftId : null,
          draftRevision: includeDraft ? _baseRevision : null,
        );
        if (!receipt.accepted) {
          throw const V3RelayException(
            statusCode: 422,
            error: 'publication_not_accepted',
          );
        }
        _publishHadDraftConflict = receipt.draftConflict == true;
        _dirty = false;
        _idempotencyKey = null;
        _pendingPublishPayload = null;
        _pendingPublishEntityType = null;
        _pendingPublishCreatedAt = null;
        _setState(V3DraftSyncState.published, clearError: true);
        // A local cleanup error must never replay an accepted publication.
        try {
          await _localStore.delete(_ownerDid, _draftId);
        } catch (_) {
          _localPersisted = false;
        }
        _plaintext = V3DraftPlaintext(
          postType: _plaintext.postType,
          boardId: _plaintext.boardId,
          threadId: _plaintext.threadId,
          parentPostId: _plaintext.parentPostId,
        );
        _draftId = _uuid.v4().toLowerCase();
        _baseRevision = 0;
        _etag = null;
        return receipt;
      } on V3RelayException catch (e) {
        if (_disposed) return null;
        if (e.error == 'idempotency_key_reused') {
          // NEVER auto-rotate the key (spec v0.3 §6.2).
          _setState(
            V3DraftSyncState.publishFailed,
            errorCode: 'idempotency_key_reused',
            errorDetail: e.detail,
          );
          await _persistLocal();
          rethrow;
        }
        if (e.error == 'idempotency_in_progress' || e.statusCode >= 500) {
          if (attempt < maxPublishAutoRetries) {
            await Future<void>.delayed(computeBackoffDelay(attempt + 1));
            continue;
          }
          _setState(V3DraftSyncState.publishUnknown, errorCode: e.error);
          await _persistLocal();
          return null;
        }
        // Deterministic 4xx (e.g. posting_requires_tier, thread_locked, 422):
        // unlock editor and preserve draft.
        _setState(
          V3DraftSyncState.publishFailed,
          errorCode: e.error,
          errorDetail: e.detail,
        );
        await _persistLocal();
        rethrow;
      } catch (_) {
        if (_disposed) return null;
        if (attempt < maxPublishAutoRetries) {
          await Future<void>.delayed(computeBackoffDelay(attempt + 1));
          continue;
        }
        _setState(V3DraftSyncState.publishUnknown, errorCode: 'network_error');
        await _persistLocal();
        return null;
      }
    }
    return null;
  }

  /// Discards the draft: cancels autosave, deletes on server (if synced), clears local cache.
  Future<void> discard() async {
    if (_disposed) return;
    _cancelTimers();
    if (_inFlightPut) {
      await _putCompleter?.future;
    }
    _setState(V3DraftSyncState.discarding, clearError: true);
    var pendingDelete = false;
    final token = sessionTokenProvider();
    if (isServerSyncActive && _baseRevision > 0 && token != null) {
      try {
        await _draftsClient.deleteDraft(
          sessionToken: token,
          draftId: _draftId,
          expectedAuthorDid: _ownerDid,
          ifMatchRevision: _baseRevision,
        );
      } on V3DraftsException catch (e) {
        if (e.statusCode != 404 && !e.isDeleted && !e.isPublished) {
          // Record pending delete locally if server rejected/failed.
          pendingDelete = true;
        }
      } catch (_) {
        pendingDelete = true;
      }
    }
    if (pendingDelete) {
      await _localStore.write(_toLocalRecord().copyWith(pendingDelete: true));
    } else if (!isGuest) {
      await _localStore.delete(_ownerDid, _draftId);
    }
    _dirty = false;
    _baseRevision = 0;
    _etag = null;
    _setState(V3DraftSyncState.discarded, clearError: true);
  }

  void _cancelTimers() {
    _localTimer?.cancel();
    _serverTimer?.cancel();
    _maxWaitTimer?.cancel();
    _maxWaitTimer = null;
    _retryTimer?.cancel();
  }

  static bool _samePlaintext(V3DraftPlaintext a, V3DraftPlaintext b) =>
      a.postType == b.postType &&
      a.boardId == b.boardId &&
      a.threadId == b.threadId &&
      a.parentPostId == b.parentPostId &&
      a.title == b.title &&
      a.body == b.body &&
      jsonEncode(a.metadata) == jsonEncode(b.metadata);

  @override
  void dispose() {
    if (_localTimer?.isActive == true) unawaited(_persistLocal());
    _disposed = true;
    _cancelTimers();
    _lifecycleListener?.dispose();
    super.dispose();
  }
}
