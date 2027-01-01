import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:ansible_domain/ansible_domain.dart';
import 'package:ansible_vc/ansible_vc.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_view_timeline_client.dart';
import 'client_integrity_service.dart';
import 'community_client.dart';
import 'community_ios.dart';
import 'forum_host_client.dart';
import 'webauthn_platform.dart';
import 'zkpassport_srs_service.dart';

import '../config/app_environment.dart';
import 'composer_draft_store.dart';
import 'v3_draft_payload_codec.dart';
import 'v3_draft_recovery.dart';
import 'v3_draft_sync_controller.dart';
import 'v3_drafts_client.dart';
import 'v3_relay_client.dart';
import 'v3_session_store.dart';
import 'v3_safety_state.dart';
import 'v3_silent_wallet_store.dart';
import 'v3_verification_client.dart';

/// Stateless Thin-Client orchestrator for Ansible / Elix V3 Phase 1.
///
/// Architectural guarantees (Constitution V2.0 + ARCHITECTURE_AND_ROADMAP_V3):
///   * **Read Plane:** Fetches timelines, threads, and public boards directly
///     from Core REST APIs into memory — ZERO Drift/SQLite
///     business storage or Delta Sync.
///   * **Write & Auth Plane:** Authenticates via P0 `ClientIntegrityService`
///     (App Attest / Play Integrity) + Keychain/Keystore session token, and
///     submits current content to Core (`POST /api/v3/content`) where Core signs
///     canonical current publication documents (`hosted_custody`) — ZERO Rust FFI signing.
///   * **Qualifications:** Reads account `trust_tier` (`0` / `1` / `2`) directly
///     from `/api/v3/auth/me`.
class V3ThinClientService extends ChangeNotifier {
  V3ThinClientService({
    required this.relayClient,
    required this.appViewClient,
    required this.integrityService,
    required this.sessionStore,
    ForumHostClient? forumHostClient,
    V3VerificationClient? verificationClient,
    WebAuthnPlatform? webAuthnPlatform,
    V3SilentWalletStore? silentWalletStore,
    V3DraftsClient? draftsClient,
    V3LocalDraftStore? localDraftStore,
    V3DraftKeyStore? draftKeyStore,
    DraftPayloadCodec? draftPayloadCodec,
    bool? serverDraftsFlagOverride,
    this.draftRecoveryCrypto = const V3DraftRecoveryCrypto(),
    this.communitySession,
    String? clientTypeOverride,
    Future<bool> Function(Uri)? openExternalUrl,
  }) : _forumHostClient =
           forumHostClient ?? ForumHostClient(baseUrl: relayClient.baseUrl),
       verificationClient =
           verificationClient ??
           V3VerificationClient(baseUrl: relayClient.baseUrl),
       _webAuthnPlatform = webAuthnPlatform ?? NativeWebAuthnPlatform(),
       silentWalletStore = silentWalletStore ?? V3SilentWalletStore(),
       draftsClient =
           draftsClient ?? V3DraftsClient(baseUrl: relayClient.baseUrl),
       localDraftStore = localDraftStore ?? V3LocalDraftStore.shared,
       draftKeyStore = draftKeyStore ?? V3DraftKeyStore.shared,
       draftPayloadCodec =
           draftPayloadCodec ??
           E2eDraftPayloadCodec(
             keyStore: draftKeyStore ?? V3DraftKeyStore.shared,
           ),
       _serverDraftsFlagOverride = serverDraftsFlagOverride,
       _clientTypeOverride = clientTypeOverride,
       _openExternalUrl =
           openExternalUrl ??
           ((uri) => launchUrl(uri, mode: LaunchMode.externalApplication)) {
    sessionStore.bindToOrigin(relayClient.baseUrl);
    safety = V3SafetyState(
      load: sessionStore.loadSafety,
      save: sessionStore.saveSafety,
    )..addListener(_notify);
    if (Uri.parse(appViewClient.baseUrl).origin !=
            Uri.parse(relayClient.baseUrl).origin ||
        _forumHostClient.baseUri.origin !=
            Uri.parse(relayClient.baseUrl).origin ||
        Uri.parse(this.verificationClient.baseUrl).origin !=
            Uri.parse(relayClient.baseUrl).origin) {
      throw ArgumentError(
        'V3 reads, writes and qualification checks must use the same Core',
      );
    }
  }

  final V3RelayClient relayClient;
  final V3DraftsClient draftsClient;
  final V3LocalDraftStore localDraftStore;
  final V3DraftKeyStore draftKeyStore;
  final DraftPayloadCodec draftPayloadCodec;

  final Set<V3DraftSyncController> _activeDraftControllers = {};
  bool _serverDraftsOptedIn = false;

  final bool? _serverDraftsFlagOverride;
  final V3DraftRecoveryCrypto draftRecoveryCrypto;

  bool get isServerDraftsFlagEnabled =>
      _serverDraftsFlagOverride ?? AppEnvironment.enableServerDrafts;
  bool get serverDraftsOptedIn => _serverDraftsOptedIn;
  bool get isServerDraftsActive =>
      isServerDraftsFlagEnabled && _serverDraftsOptedIn && isAuthenticated;

  void registerDraftController(V3DraftSyncController controller) {
    _activeDraftControllers.add(controller);
    controller.setAccountCallbacks(
      onBlocked: (error) => _onDraftSyncBlocked(controller.ownerDid, error),
      onRetry: retryServerDraftSync,
    );
  }

  void unregisterDraftController(V3DraftSyncController controller) {
    _activeDraftControllers.remove(controller);
  }

  int _draftSyncEpoch = 0;
  String? _draftSyncLoadToken;
  Future<bool>? _draftSyncLoad;
  String? _serverDraftsError;
  String? get serverDraftsError => _serverDraftsError;

  V3DraftRecoveryStatus _draftRecoveryStatus = V3DraftRecoveryStatus.unknown;
  V3DraftRecoveryStatus get draftRecoveryStatus => _draftRecoveryStatus;
  bool _draftRecoveryAvailable = false;
  bool get draftRecoveryAvailable => _draftRecoveryAvailable;
  bool _savingDraftRecovery = false;
  bool _draftRecoverySkipped = false;
  bool get draftRecoverySkipped => _draftRecoverySkipped;
  Future<void>? _draftRecoveryCheck;
  Future<void> _draftMetadataQueue = Future<void>.value();

  Future<Map<String, dynamic>> _readDraftMetadata(String did) async {
    await _draftMetadataQueue;
    return await draftKeyStore.readSyncMetadata(did) ?? <String, dynamic>{};
  }

  Future<void> _updateDraftMetadata(String did, Map<String, dynamic> patch) {
    final next = _draftMetadataQueue.then((_) async {
      final current =
          await draftKeyStore.readSyncMetadata(did) ?? <String, dynamic>{};
      await draftKeyStore.writeSyncMetadata(did, {...current, ...patch});
    });
    _draftMetadataQueue = next.catchError((Object _) {});
    return next;
  }

  bool _isDraftSession(String token, String did) =>
      !_disposed && _session?.sessionToken == token && account?.did == did;

  void _resetDraftSyncState() {
    _draftSyncEpoch++;
    _serverDraftsOptedIn = false;
    _serverDraftsError = null;
    _draftRecoveryStatus = V3DraftRecoveryStatus.unknown;
    _draftRecoveryAvailable = false;
    _draftRecoverySkipped = false;
    _draftSyncLoad = null;
    _draftSyncLoadToken = null;
    _draftRecoveryCheck = null;
  }

  static String _draftErrorCode(Object error) =>
      error is V3DraftsException ? error.error : 'draft_sync_unavailable';

  /// Reads account settings and enables E2EE sync only when never configured.
  /// Failures keep local drafts and are not retried automatically.
  Future<bool> loadServerDraftsOptIn() {
    final token = _session?.sessionToken;
    final did = account?.did;
    if (token == null || did == null || !isServerDraftsFlagEnabled) {
      _serverDraftsOptedIn = false;
      return Future.value(false);
    }
    if (_draftSyncLoad != null && _draftSyncLoadToken == token) {
      return _draftSyncLoad!;
    }
    final future = _loadServerDrafts(token, did, _draftSyncEpoch);
    late final Future<bool> tracked;
    tracked = future.whenComplete(() {
      if (identical(_draftSyncLoad, tracked)) {
        _draftSyncLoad = null;
        _draftSyncLoadToken = null;
      }
    });
    _draftSyncLoad = tracked;
    _draftSyncLoadToken = token;
    return tracked;
  }

  Future<bool> _loadServerDrafts(String token, String did, int epoch) async {
    bool current() => _isDraftSession(token, did) && epoch == _draftSyncEpoch;
    try {
      final metadata = await _readDraftMetadata(did);
      if (!current()) return false;
      var settings = await draftsClient.getDraftSync(sessionToken: token);
      if (!current()) return false;

      if (metadata['pending_disable'] == true) {
        // Finish a previously confirmed disable; never turn sync back on.
        if (settings.enabled || settings.isUnset) {
          settings = await draftsClient.putDraftSync(
            sessionToken: token,
            enabled: false,
            expectedAuthorDid: did,
            deleteEnvelopes: true,
          );
          if (!current()) return false;
          if (settings.enabled) {
            throw StateError('draft_consent_not_confirmed');
          }
        }
        await _markLocalDraftsUnsynced(did);
        await _updateDraftMetadata(did, {'pending_disable': false});
        if (!current()) return false;
      } else if (settings.isUnset) {
        settings = await draftsClient.putDraftSync(
          sessionToken: token,
          enabled: true,
          expectedAuthorDid: did,
          onlyIfUnset: true,
        );
        if (!current()) return false;
        if (!settings.enabled && settings.isUnset) {
          throw StateError('draft_consent_not_confirmed');
        }
      }

      _serverDraftsError = null;
      _serverDraftsOptedIn = settings.enabled;
      _notify();
      if (settings.enabled) {
        for (final c in _activeDraftControllers.toList()) {
          c.onAccountSyncAvailable();
        }
        unawaited(refreshDraftRecovery());
      }
      return _serverDraftsOptedIn;
    } catch (error) {
      if (!current()) return false;
      _serverDraftsOptedIn = false;
      _serverDraftsError = _draftErrorCode(error);
      _notify();
      return false;
    }
  }

  Future<bool> retryServerDraftSync() async {
    final ok = await loadServerDraftsOptIn();
    if (ok) {
      for (final c in _activeDraftControllers.toList()) {
        c.clearSyncBlock();
      }
    }
    return ok;
  }

  void _onDraftSyncBlocked(String did, V3DraftsException error) {
    if (_disposed || account?.did != did) return;
    _draftSyncEpoch++;
    _serverDraftsOptedIn = false;
    _serverDraftsError = error.error;
    _notify();
  }

  Future<void> setServerDraftsOptIn(
    bool enabled, {
    bool deleteEnvelopes = true,
    bool allowUndecryptableDeletion = false,
  }) async {
    final did = account?.did;
    final token = _session?.sessionToken;
    if (did == null || token == null || !isServerDraftsFlagEnabled) return;
    final epoch = ++_draftSyncEpoch;
    final previousLoad = _draftSyncLoad;
    _draftSyncLoad = null;
    _draftSyncLoadToken = null;
    if (previousLoad != null) {
      try {
        await previousLoad;
      } catch (_) {}
    }
    _assertCurrent(token);
    if (epoch != _draftSyncEpoch) return;

    try {
      if (!enabled) {
        _serverDraftsOptedIn = false;
        _notify();
        for (final c in _activeDraftControllers.toList()) {
          await c.prepareForSyncDisable();
        }
        _assertCurrent(token);
        await _saveServerDraftsLocally(
          token,
          did,
          allowUndecryptableDeletion: allowUndecryptableDeletion,
        );
        _assertCurrent(token);
        await _updateDraftMetadata(did, {'pending_disable': true});
        _assertCurrent(token);
      }
      final settings = await draftsClient.putDraftSync(
        sessionToken: token,
        enabled: enabled,
        expectedAuthorDid: did,
        deleteEnvelopes: !enabled,
      );
      _assertCurrent(token);
      if (epoch != _draftSyncEpoch) return;
      if (settings.enabled != enabled) {
        throw StateError('draft_consent_not_confirmed');
      }
      final metadata = await _readDraftMetadata(did);
      if (!enabled || metadata['pending_disable'] == true) {
        await _markLocalDraftsUnsynced(did);
        for (final c in _activeDraftControllers.toList()) {
          await c.onAccountSyncDisabled();
        }
      }
      _assertCurrent(token);
      await _updateDraftMetadata(did, {
        'pending_disable': false,
        if (!enabled) 'recovery_skipped': null,
      });
      _assertCurrent(token);
      _serverDraftsError = null;
      _serverDraftsOptedIn = enabled;
      _draftRecoveryStatus = V3DraftRecoveryStatus.unknown;
      if (!enabled) _draftRecoverySkipped = false;
      _notify();
      if (enabled) {
        for (final c in _activeDraftControllers.toList()) {
          c.clearSyncBlock();
        }
        unawaited(refreshDraftRecovery());
      }
    } catch (error) {
      if (_isDraftSession(token, did) && epoch == _draftSyncEpoch) {
        _serverDraftsOptedIn = false;
        _serverDraftsError = error is V3UndecryptableDraftsException
            ? 'draft_disable_undecryptable'
            : _draftErrorCode(error);
        _notify();
      }
      rethrow;
    }
  }

  Future<void> _saveServerDraftsLocally(
    String token,
    String did, {
    required bool allowUndecryptableDeletion,
  }) async {
    final serverDrafts = <V3ServerDraft>[];
    String? cursor;
    final seen = <String>{};
    do {
      final page = await draftsClient.listDrafts(
        sessionToken: token,
        limit: 50,
        cursor: cursor,
      );
      _assertCurrent(token);
      serverDrafts.addAll(page.drafts);
      cursor = page.nextCursor;
      if (cursor != null && !seen.add(cursor)) {
        throw StateError('invalid_server_response');
      }
    } while (cursor != null && cursor.isNotEmpty);

    final decoded = <({V3ServerDraft draft, V3DraftPlaintext plain})>[];
    var undecryptableCount = 0;
    for (final draft in serverDrafts) {
      try {
        final plain = await draftPayloadCodec.decode(
          accountDid: did,
          draftId: draft.id,
          kind: draft.kind,
          envelope: draft.envelope,
        );
        decoded.add((draft: draft, plain: plain));
      } catch (_) {
        undecryptableCount++;
      }
      _assertCurrent(token);
    }
    if (undecryptableCount > 0 && !allowUndecryptableDeletion) {
      throw V3UndecryptableDraftsException(count: undecryptableCount);
    }
    for (final item in decoded) {
      final local = await localDraftStore.read(did, item.draft.id);
      final p = item.plain;
      var id = item.draft.id;
      if (local != null) {
        final same =
            local.title == p.title &&
            local.body == p.body &&
            local.postType == p.postType &&
            local.boardId == p.boardId &&
            local.threadId == p.threadId &&
            local.parentPostId == p.parentPostId &&
            jsonEncode(local.metadata) == jsonEncode(p.metadata);
        if (same) continue;
        if (local.dirty || local.publishUnknown || local.pendingDelete) {
          // Keep differing server content as a separate local copy.
          id = const Uuid().v4().toLowerCase();
        }
      }
      _assertCurrent(token);
      await localDraftStore.write(
        V3LocalDraftRecord(
          id: id,
          ownerDid: did,
          kind: item.draft.kind.wire,
          postType: p.postType,
          boardId: p.boardId,
          threadId: p.threadId,
          parentPostId: p.parentPostId,
          title: p.title,
          body: p.body,
          metadata: Map<String, dynamic>.from(p.metadata),
          deviceId: p.deviceId,
          localVersion: (local?.localVersion ?? 0) + 1,
          dirty: true,
          updatedAt: p.clientUpdatedAt ?? item.draft.updatedAt,
        ),
      );
    }
  }

  Future<void> _markLocalDraftsUnsynced(String did) async {
    final all = await localDraftStore.listForAccount(did);
    for (final rec in all) {
      if (rec.pendingDelete) {
        await localDraftStore.delete(did, rec.id);
      } else {
        await localDraftStore.write(
          rec.copyWith(
            baseRevision: 0,
            clearEtag: true,
            dirty: rec.hasUserText,
            localVersion: rec.localVersion + 1,
          ),
        );
      }
    }
  }

  Future<void> refreshDraftRecovery() {
    final pending = _draftRecoveryCheck;
    if (pending != null) return pending;
    final token = _session?.sessionToken;
    final did = account?.did;
    if (token == null || did == null || !isServerDraftsActive) {
      return Future<void>.value();
    }
    late final Future<void> future;
    future = () async {
      try {
        final server = await draftsClient.getDraftKeys(sessionToken: token);
        final local = await draftKeyStore.load(did);
        final metadata = await _readDraftMetadata(did);
        if (!_isDraftSession(token, did) || !isServerDraftsActive) return;
        _draftRecoveryAvailable = V3DraftRecoveryCrypto.hasRecoveryEnvelope(
          server,
        );
        if (server.keyId != null &&
            (local == null || local.keyId != server.keyId)) {
          _draftRecoveryStatus = V3DraftRecoveryStatus.locked;
        } else if (server.keyId != null &&
            V3DraftRecoveryCrypto.hasRecoveryEnvelope(server)) {
          _draftRecoveryStatus = V3DraftRecoveryStatus.configured;
        } else {
          if (local == null) {
            await draftKeyStore.ensure(did);
            if (!_isDraftSession(token, did)) return;
          }
          _draftRecoveryStatus = V3DraftRecoveryStatus.missing;
        }
        final keyId = (await draftKeyStore.load(did))?.keyId;
        if (!_isDraftSession(token, did)) return;
        _draftRecoverySkipped =
            keyId != null && metadata['recovery_skipped'] == keyId;
        _notify();
      } catch (_) {
        // Recovery setup must never block composing or local saving.
      } finally {
        if (identical(_draftRecoveryCheck, future)) {
          _draftRecoveryCheck = null;
        }
      }
    }();
    _draftRecoveryCheck = future;
    return future;
  }

  String generateDraftRecoveryCode() => draftKeyStore.generateRecoveryCode();

  Future<void> skipDraftRecovery() async {
    final did = account?.did;
    if (did == null) return;
    _draftRecoverySkipped = true;
    _notify();
    try {
      final key = await draftKeyStore.load(did);
      if (key != null) {
        await _updateDraftMetadata(did, {'recovery_skipped': key.keyId});
      }
    } catch (_) {
      // The in-memory warning remains visible.
    }
  }

  Future<void> saveDraftRecoveryCode(
    String code, {
    bool replaceExisting = false,
  }) async {
    if (_savingDraftRecovery) {
      throw StateError('draft_recovery_save_in_progress');
    }
    _savingDraftRecovery = true;
    try {
      await _saveDraftRecoveryCode(code, replaceExisting);
    } finally {
      _savingDraftRecovery = false;
    }
  }

  Future<void> _saveDraftRecoveryCode(
    String code,
    bool replaceExisting,
  ) async {
    final token = _session?.sessionToken;
    final did = account?.did;
    if (token == null || did == null || !isServerDraftsActive) {
      throw StateError('draft_sync_inactive');
    }
    final server = await draftsClient.getDraftKeys(sessionToken: token);
    _assertCurrent(token);
    final V3DraftKeyMaterial key;
    if (server.keyId != null) {
      final local = await draftKeyStore.load(did);
      if (local == null || local.keyId != server.keyId) {
        throw StateError('draft_key_locked');
      }
      key = local;
    } else {
      if (replaceExisting) throw StateError('draft_recovery_unavailable');
      key = await draftKeyStore.ensure(did);
    }
    final existing = server.envelopes
        .where((e) => e.method == 'recovery_code')
        .toList();
    if (existing.length == 1) {
      // Recover an earlier write whose response may have been lost.
      try {
        final opened = await draftRecoveryCrypto.unwrap(
          did: did,
          server: server,
          recoveryCode: code,
        );
        _assertCurrent(token);
        if (opened.keyId == key.keyId &&
            listEquals(opened.keyBytes, key.keyBytes)) {
          await _finishDraftRecoverySave(did);
          return;
        }
      } on V3DraftRecoveryException {
        // A different code is expected when replacing an existing one.
      }
    }
    if (replaceExisting && existing.length != 1) {
      throw StateError('draft_recovery_unavailable');
    }
    if (existing.isNotEmpty && !replaceExisting) {
      _draftRecoveryAvailable = true;
      _draftRecoveryStatus = V3DraftRecoveryStatus.configured;
      _notify();
      throw StateError('draft_recovery_already_configured');
    }
    final wrapped = await draftRecoveryCrypto.wrap(
      did: did,
      key: key,
      recoveryCode: code,
      server: server,
    );
    _assertCurrent(token);
    final epoch = _draftSyncEpoch;
    if (!isServerDraftsActive) throw StateError('draft_sync_inactive');
    final old = replaceExisting ? existing.single : null;
    // Overwriting the same envelope ID replaces the old code in one request.
    // Never delete the old envelope before the new one is saved.
    final envelopeId = old?.envelopeId ?? wrapped.envelopeId;
    final body = <String, dynamic>{
      ...wrapped.body,
      if (old != null) 'replace_existing': true,
      if (old != null) 'previous_envelope_nonce': old.nonce,
    };
    final result = await draftsClient.putDraftKeyEnvelope(
      sessionToken: token,
      envelopeId: envelopeId,
      body: body,
      createOnly: server.keyId == null,
    );
    _assertCurrent(token);
    if (epoch != _draftSyncEpoch || !isServerDraftsActive) {
      throw StateError('draft_sync_inactive');
    }
    if (result.keyId != key.keyId) {
      throw StateError('draft_recovery_not_confirmed');
    }
    if (old != null) {
      final recovery = result.envelopes
          .where((e) => e.method == 'recovery_code')
          .toList();
      if (recovery.length != 1 ||
          recovery.single.wrappedKey != body['wrapped_key'] ||
          recovery.single.nonce != body['nonce']) {
        throw StateError('draft_recovery_not_confirmed');
      }
    }
    await _finishDraftRecoverySave(did);
  }

  Future<void> _finishDraftRecoverySave(String did) async {
    if (account?.did != did) throw StateError('draft_sync_inactive');
    await _updateDraftMetadata(did, {'recovery_skipped': null});
    if (account?.did != did) throw StateError('draft_sync_inactive');
    _draftRecoveryStatus = V3DraftRecoveryStatus.configured;
    _draftRecoveryAvailable = true;
    _draftRecoverySkipped = false;
    _notify();
  }

  Future<bool> hasLocalDraftKey() async {
    final did = account?.did;
    if (did == null) return false;
    try {
      return await draftKeyStore.load(did) != null;
    } catch (_) {
      // Warn the user if local storage cannot establish whether a key exists.
      return true;
    }
  }

  Future<void> unlockDraftsWithRecoveryCode(String code) async {
    final token = _session?.sessionToken;
    final did = account?.did;
    if (token == null || did == null || !isServerDraftsActive) {
      throw StateError('draft_sync_inactive');
    }
    final server = await draftsClient.getDraftKeys(sessionToken: token);
    _assertCurrent(token);
    _draftRecoveryAvailable = V3DraftRecoveryCrypto.hasRecoveryEnvelope(server);
    _notify();
    final key = await draftRecoveryCrypto.unwrap(
      did: did,
      server: server,
      recoveryCode: code,
    );
    _assertCurrent(token);
    await draftKeyStore.save(did, key);
    _assertCurrent(token);
    _draftRecoveryAvailable = true;
    _draftRecoveryStatus = V3DraftRecoveryStatus.configured;
    _draftRecoverySkipped = false;
    _notify();
    for (final c in _activeDraftControllers.toList()) {
      c.clearSyncBlock();
    }
  }

  /// Flushes active draft controllers up to [timeout] before logout.
  Future<void> flushActiveDrafts({
    Duration timeout = const Duration(seconds: 3),
  }) async {
    if (_activeDraftControllers.isEmpty) return;
    try {
      await Future.wait(_activeDraftControllers.toList().map((c) => c.flush()))
          .timeout(timeout);
    } catch (_) {}
  }

  Future<bool> hasUnsyncedLocalDrafts() async {
    final did = account?.did;
    if (did == null) return false;
    try {
      return await localDraftStore.hasUnsynced(did);
    } catch (_) {
      // An unavailable keystore cannot establish that there is nothing to keep.
      return true;
    }
  }

  final AppViewTimelineClient appViewClient;
  final ClientIntegrityService integrityService;
  final V3SessionStore sessionStore;
  final CommunityClient? Function(String did)? communitySession;

  bool get communityAvailable =>
      communitySession != null ||
      (_clientType == 'ios' &&
          CommunityIOS.configured &&
          account?.custodyClass == 'hosted_custody');

  Future<CommunityClient?> openCommunity(String did) async {
    if (!communityAvailable || account?.did != did) return null;
    if (communitySession != null) return communitySession!(did);
    final current = communityAccountGuard();
    return CommunityIOS.open(
      did,
      (commitment) => _authenticated((token) async {
        if (!current()) throw StateError('session_changed');
        final proof = await _proof('community_exchange', token: token);
        if (!current()) throw StateError('session_changed');
        return relayClient.communityAuthorization(token, commitment, proof);
      }),
      current,
    );
  }

  bool Function() communityAccountGuard() {
    final epoch = _epoch;
    final did = account?.did;
    return () =>
        !_disposed && did != null && epoch == _epoch && did == account?.did;
  }

  late final V3SafetyState safety;
  bool isAuthorBlocked(String did) =>
      account != null &&
      (safety.owner != account!.did ||
          !safety.ready ||
          safety.blocked.contains(did));

  Set<String> _subscribedBoards = {};
  Set<String> get subscribedBoards => Set.unmodifiable(_subscribedBoards);
  bool subscriptionsReady = false;
  bool subscriptionsLoading = false;
  bool subscriptionsFailed = false;
  bool subscriptionSaving = false;
  int _subscriptionRequest = 0;

  void _resetSubscriptions() {
    _subscriptionRequest++;
    _subscribedBoards = {};
    subscriptionsReady = false;
    subscriptionsLoading = false;
    subscriptionsFailed = false;
    subscriptionSaving = false;
  }

  Future<bool> hasLegacyClaim(String owner, String did) => _authenticated((
    token,
  ) async {
    final response = await relayClient.legacyClaim(token, null);
    if (account?.did != owner || response['target_did'] != owner) {
      throw StateError('account_changed');
    }
    return (response['claims'] as List).any((row) => row['source_did'] == did);
  });

  Future<Map<String, dynamic>> claimRequest(
    String owner,
    Map<String, dynamic> request,
  ) async {
    final result = await _authenticated((token) async {
      if (account?.did != owner || request['target_did'] != owner) {
        throw StateError('account_changed');
      }
      final proof = request['step'] == 'start'
          ? null
          : await _proof('legacy_claim', token: token);
      return relayClient.legacyClaim(token, {
        ...request,
        if (proof != null) 'client_integrity': proof.toJson(),
      });
    });
    if (result['step'] == 'complete' && result['target_did'] == owner) {
      _privateHomeRevision++;
      _notify();
    }
    return result;
  }

  int _privateHomeRevision = 0;
  int get privateHomeRevision => _privateHomeRevision;

  Future<bool> privateAuthor(
    String owner,
    String did, {
    bool? subscribed,
  }) async {
    if (account?.did != owner || did == owner || isAuthorBlocked(did)) {
      throw StateError('invalid_private_author');
    }
    final active = await _authenticated(
      (token) => relayClient.privateAuthor(token, owner, did, subscribed),
    );
    if (subscribed != null) {
      _privateHomeRevision++;
      notifyListeners();
    }
    return active;
  }

  Future<void> reloadSubscriptions() async {
    if (!isAuthenticated || subscriptionSaving || subscriptionsLoading) return;
    final request = ++_subscriptionRequest;
    final token = _session!.sessionToken;
    subscriptionsLoading = true;
    _notify();
    try {
      final ids = await _authenticated(relayClient.boardSubscriptions);
      if (_disposed ||
          request != _subscriptionRequest ||
          _session?.sessionToken != token) {
        return;
      }
      _subscribedBoards = ids;
      subscriptionsReady = true;
      subscriptionsFailed = false;
    } catch (_) {
      if (request == _subscriptionRequest) subscriptionsFailed = true;
    } finally {
      if (request == _subscriptionRequest) {
        subscriptionsLoading = false;
        _notify();
      }
    }
  }

  Future<void> setBoardSubscription(String id, bool subscribed) async {
    if (subscriptionSaving || !subscriptionsReady) return;
    final token = _session?.sessionToken;
    final request = ++_subscriptionRequest;
    subscriptionsLoading = false;
    subscriptionSaving = true;
    _notify();
    try {
      final canonicalId = await _authenticated(
        (token) => relayClient.setBoardSubscription(token, id, subscribed),
      );
      if (_disposed ||
          request != _subscriptionRequest ||
          _session?.sessionToken != token) {
        return;
      }
      if (subscribed) {
        _subscribedBoards.add(canonicalId);
      } else {
        _subscribedBoards.remove(canonicalId);
      }
      subscriptionsFailed = false;
    } finally {
      if (request == _subscriptionRequest) {
        subscriptionSaving = false;
        _notify();
      }
    }
  }

  int? lastSafetyReceipt;

  Future<void> reloadSafety() async {
    lastSafetyReceipt = null;
    final current = _session;
    await safety.activate(
      account?.did,
      current == null
          ? null
          : (report) async {
              _assertCurrent(current.sessionToken);
              lastSafetyReceipt = await _authenticated(
                (token) => relayClient.reportSafety(
                  sessionToken: token,
                  report: report,
                ),
              );
            },
    );
    unawaited(safety.flush());
  }

  final ForumHostClient _forumHostClient;
  final V3VerificationClient verificationClient;
  final WebAuthnPlatform _webAuthnPlatform;
  final V3SilentWalletStore silentWalletStore;
  final String? _clientTypeOverride;

  final Future<bool> Function(Uri) _openExternalUrl;
  V3SessionState? _session;
  int _epoch = 0;
  int _accountVersion = 0;
  bool _disposed = false;
  Timer? _expiryTimer;
  Future<void> _storageQueue = Future.value();
  bool qualificationsCurrent = false;
  String? walletStorageWarning;
  ({V3OAuthStartResult start, String redirectUri, String token})? _pendingOAuth;
  static const oauthRedirectUri = 'https://elix.cool/oauth/callback';
  static const oauthAppCallbackUri = 'elix://oauth/callback';

  Future<void> _persistOAuthPending(Map<String, dynamic>? data) {
    final write = _storageQueue.then(
      (_) => data == null
          ? sessionStore.clearOAuthPending()
          : sessionStore.saveOAuthPending(data),
    );
    _storageQueue = write.catchError((Object _) {});
    return write;
  }

  Future<void> _restoreOAuthPending() async {
    final current = _session;
    if (current == null) return;
    final data = await sessionStore.loadOAuthPending();
    if (_session?.sessionToken != current.sessionToken || data == null) return;
    final expires = DateTime.tryParse(data['expires_at'] as String? ?? '');
    if (data['session_id'] != current.sessionId ||
        data['account_did'] != current.account.did ||
        data['redirect_uri'] != oauthRedirectUri ||
        expires == null ||
        !expires.isAfter(DateTime.now().toUtc()) ||
        !const {'google', 'github'}.contains(data['provider']) ||
        (data['state'] as String? ?? '').isEmpty) {
      await _persistOAuthPending(null);
      return;
    }
    _pendingOAuth = (
      start: V3OAuthStartResult(
        provider: data['provider'] as String,
        state: data['state'] as String,
        authorizeUrl: '',
        expiresAt: expires,
      ),
      redirectUri: oauthRedirectUri,
      token: current.sessionToken,
    );
  }

  V3SessionState? get session => _session;
  Future<void> Function(String sessionToken)? beforeLogout;
  V3AccountState? get account => isAuthenticated ? _session?.account : null;
  bool get isAuthenticated => _session != null && !_session!.isExpired;
  V3TrustTier get trustTier => account?.trustTier ?? V3TrustTier.lv0Guest;

  String get _clientType {
    if (_clientTypeOverride != null) return _clientTypeOverride;
    if (kIsWeb) return 'web';
    if (Platform.isIOS) return 'ios';
    if (Platform.isAndroid) return 'android';
    return 'web';
  }

  Future<void> _persistSession() {
    final snapshot = _session;
    final write = _storageQueue.then(
      (_) =>
          snapshot == null ? sessionStore.clear() : sessionStore.save(snapshot),
    );
    _storageQueue = write.catchError((Object _) {});
    return write;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _scheduleExpiry() {
    _expiryTimer?.cancel();
    final expires = _session?.expiresAt;
    if (expires != null) {
      _expiryTimer = Timer(expires.difference(DateTime.now().toUtc()), () {
        unawaited(_clearSession().catchError((Object _) {}));
      });
    }
  }

  Future<void> _clearSession() async {
    _epoch++;
    _session = null;
    _resetDraftSyncState();
    _resetSubscriptions();
    lastSafetyReceipt = null;
    await safety.activate(null, null);
    _pendingOAuth = null;
    qualificationsCurrent = false;
    _expiryTimer?.cancel();
    _notify();
    await _persistSession();
  }

  void _assertCurrent(String token) {
    if (_disposed || !isAuthenticated || _session?.sessionToken != token) {
      throw const V3RelayException(
        statusCode: 401,
        error: 'hosted_session_changed',
      );
    }
  }

  Future<T> _authenticated<T>(Future<T> Function(String token) work) async {
    final token = _requireSessionToken();
    final epoch = _epoch;
    try {
      final value = await work(token);
      _assertCurrent(token);
      if (epoch != _epoch) {
        throw const V3RelayException(
          statusCode: 401,
          error: 'hosted_session_changed',
        );
      }
      return value;
    } on V3RelayException catch (error) {
      if (_session?.sessionToken == token && epoch == _epoch) {
        if (error.isSessionFailure) {
          await _clearSession();
        } else if (error.statusCode == 403) {
          // A qualification may expire during a valid login. Refresh the UI,
          // but never retry a rejected write or launch NFC automatically.
          qualificationsCurrent = false;
          await refreshAccount();
        }
      }
      rethrow;
    }
  }

  Future<ClientIntegrityProof> _proof(String action, {String? token}) async {
    final proof = await integrityService.obtainProof(
      action: action,
      fetchChallenge: (platform, action) => relayClient.issueIntegrityChallenge(
        platform: platform,
        action: action,
      ),
    );
    if (token != null) _assertCurrent(token);
    return proof;
  }

  void _checkEpoch(int epoch) {
    if (_disposed || epoch != _epoch) {
      throw const V3RelayException(
        statusCode: 401,
        error: 'hosted_session_changed',
      );
    }
  }

  int _beginAuthentication() {
    if (!const {'ios', 'android'}.contains(_clientType)) {
      throw const V3RelayException(
        statusCode: 400,
        error: 'native_sign_in_unsupported_platform',
        fallbackHint: 'Use the web client to sign in on this platform.',
      );
    }
    _pendingOAuth = null;
    unawaited(_persistOAuthPending(null));
    return ++_epoch;
  }

  Future<V3SessionState> _acceptSession(V3SessionState next, int epoch) async {
    if (!_disposed &&
        epoch == _epoch &&
        account != null &&
        account?.did != next.account.did) {
      await flushActiveDrafts();
    }
    if (_disposed || epoch != _epoch) {
      // Do not leave an orphan login active after a cancelled/switched login.
      try {
        await relayClient.logout(sessionToken: next.sessionToken);
      } catch (_) {}
      throw const V3RelayException(
        statusCode: 401,
        error: 'hosted_session_changed',
      );
    }
    if (next.sessionToken.isEmpty ||
        next.account.did.isEmpty ||
        next.isExpired) {
      throw const V3RelayException(
        statusCode: 502,
        error: 'invalid_auth_response',
      );
    }
    _accountVersion++;
    _session = next;
    _resetDraftSyncState();
    qualificationsCurrent = true;
    walletStorageWarning = null;
    try {
      await _persistSession();
    } catch (_) {
      if (epoch == _epoch) {
        _session = null;
        qualificationsCurrent = false;
        _notify();
        try {
          await _persistSession();
        } catch (_) {}
      }
      try {
        await relayClient.logout(sessionToken: next.sessionToken);
      } catch (_) {}
      throw const V3RelayException(
        statusCode: 503,
        error: 'session_storage_unavailable',
      );
    }
    _checkEpoch(epoch);
    _resetSubscriptions();
    unawaited(reloadSubscriptions());
    await reloadSafety();
    _checkEpoch(epoch);
    _scheduleExpiry();
    unawaited(loadServerDraftsOptIn());
    _notify();
    return next;
  }

  /// Restores only this Core's session. No wallet, NFC, local identity or sync.
  Future<V3SessionState?> restoreSession() async {
    final epoch = _epoch;
    await _storageQueue;
    V3SessionState? stored;
    try {
      stored = await sessionStore.load();
    } catch (_) {
      if (!_disposed && epoch == _epoch) {
        qualificationsCurrent = false;
        _notify();
      }
      return null;
    }
    if (_disposed || epoch != _epoch) return _session;
    _session = stored;
    unawaited(loadServerDraftsOptIn());
    _resetSubscriptions();
    unawaited(reloadSubscriptions());
    await reloadSafety();
    if (_disposed || epoch != _epoch) return _session;
    _scheduleExpiry();
    if (stored != null) {
      await refreshAccount();
      await _restoreOAuthPending();
    }
    _notify();
    return _session;
  }

  Future<V3AccountState?> refreshAccount() async {
    final current = _session;
    final epoch = _epoch;
    final accountVersion = _accountVersion;
    if (current == null) return null;
    if (current.isExpired) {
      await _clearSession();
      return null;
    }
    try {
      final updated = await relayClient.me(sessionToken: current.sessionToken);
      if (!_disposed && epoch == _epoch && accountVersion == _accountVersion) {
        await _updateCachedAccount(
          updated,
          expectedToken: current.sessionToken,
        );
      }
    } on V3RelayException catch (error) {
      if (!_disposed && epoch == _epoch && accountVersion == _accountVersion) {
        if (error.isUnauthorized) {
          await _clearSession();
        } else {
          qualificationsCurrent = false;
          _notify();
        }
      }
    } catch (_) {
      if (!_disposed && epoch == _epoch && accountVersion == _accountVersion) {
        qualificationsCurrent = false;
        _notify();
      }
    }
    return account;
  }

  Future<Map<String, dynamic>> startEmailAuth({
    required String email,
    required String purpose,
    String? handle,
  }) async {
    final proof = await _proof('auth_email_otp');
    return relayClient.startEmailAuth(
      email: email,
      purpose: purpose,
      handle: handle,
      integrity: proof,
    );
  }

  Future<V3SessionState> verifyEmailAuth({
    required String email,
    required String challengeId,
    required String code,
  }) async {
    final epoch = _beginAuthentication();
    final proof = await _proof('auth_email_verify');
    _checkEpoch(epoch);
    return _acceptSession(
      await relayClient.verifyEmailAuth(
        email: email,
        challengeId: challengeId,
        code: code,
        clientType: _clientType,
        integrity: proof,
      ),
      epoch,
    );
  }

  /// Registers a new V3 account using OS Passkey (FaceID / TouchID / Hybrid QR).
  Future<V3SessionState> registerWithPasskey({
    required String handle,
    String label = 'Mobile Passkey',
  }) async {
    final epoch = _beginAuthentication();
    final options = await relayClient.passkeyRegisterOptions(handle: handle);
    _checkEpoch(epoch);
    final challengeId = options['challenge_id'] as String? ?? '';
    final publicKey = Map<String, dynamic>.from(
      options['publicKey'] as Map? ?? const {},
    );
    final credential = await _webAuthnPlatform.register(publicKey);
    _checkEpoch(epoch);
    final proof = await integrityService.obtainProof(
      action: 'auth_register',
      fetchChallenge: (platform, action) => relayClient.issueIntegrityChallenge(
        platform: platform,
        action: action,
      ),
    );

    _checkEpoch(epoch);
    final created = await relayClient.passkeyRegisterVerify(
      challengeId: challengeId,
      credential: credential,
      clientType: _clientType,
      integrity: proof,
      label: label,
    );
    return _acceptSession(created, epoch);
  }

  /// Signs in using OS Passkey (FaceID / TouchID / discoverable Hybrid QR).
  Future<V3SessionState> loginWithPasskey({String? handle}) async {
    final epoch = _beginAuthentication();
    final options = await relayClient.passkeyLoginOptions(handle: handle);
    _checkEpoch(epoch);
    final challengeId = options['challenge_id'] as String? ?? '';
    final publicKey = Map<String, dynamic>.from(
      options['publicKey'] as Map? ?? const {},
    );
    final credential = await _webAuthnPlatform.authenticate(publicKey);
    _checkEpoch(epoch);
    final proof = await integrityService.obtainProof(
      action: 'auth_login',
      fetchChallenge: (platform, action) => relayClient.issueIntegrityChallenge(
        platform: platform,
        action: action,
      ),
    );

    _checkEpoch(epoch);
    final loggedIn = await relayClient.passkeyLoginVerify(
      challengeId: challengeId,
      credential: credential,
      clientType: _clientType,
      integrity: proof,
    );
    return _acceptSession(loggedIn, epoch);
  }

  Future<void> logout({bool keepEncryptedDrafts = false}) async {
    final current = _session;
    final did = current?.account.did;
    if (current != null) {
      try {
        await beforeLogout?.call(current.sessionToken);
      } catch (_) {}
    }
    try {
      await _clearSession();
    } finally {
      if (current != null) {
        try {
          await relayClient.logout(sessionToken: current.sessionToken);
        } catch (_) {}
      }
    }
    if (did != null) {
      try {
        if (keepEncryptedDrafts) {
          // Keep DK + unsynced encrypted drafts so the same account can recover on re-login.
          await localDraftStore.clearSyncedForAccount(did);
        } else {
          await localDraftStore.clearAllForAccount(did);
          await draftKeyStore.delete(did);
        }
      } catch (_) {}
    }
    _resetDraftSyncState();
    // Credentials belong to the account, not to this login's lifetime.
  }

  // --- Read Plane (Direct Core REST API — Zero Local Storage) ---

  Future<AppViewTimelinePage> fetchExploreFeed({
    int? cursor,
    int limit = 50,
    String sort = 'chronological',
    int minTrustTier = 0,
  }) {
    return appViewClient.fetchExplore(
      includeEngagement: false,
      viewerDid: account?.did,
      cursor: cursor,
      limit: limit,
      sort: sort,
      minTrustTier: minTrustTier,
    );
  }

  Future<AppViewTimelinePage> fetchHomeFeed({
    int? cursor,
    int? limit,
    String sort = 'chronological',
    int minTrustTier = 0,
  }) {
    final current = _session;
    // Match Web Home: small first page, up to 50 older items per cursor.
    final pageSize = limit ?? (cursor == null ? 10 : 50);
    if (!isAuthenticated) {
      return appViewClient.fetchExplore(
        guestHome: true,
        includeEngagement: false,
        cursor: cursor,
        limit: pageSize,
        sort: sort,
        minTrustTier: minTrustTier,
      );
    }
    return appViewClient.fetchHome(
      includeEngagement: false,
      readerDid: current!.account.did,
      sessionToken: current.sessionToken,
      sort: sort,
      minTrustTier: minTrustTier,
      cursor: cursor,
      limit: pageSize,
    );
  }

  Future<AppViewTimelinePage> fetchThread(
    String threadId, {
    int? cursor,
    int limit = 100,
    int minTrustTier = 0,
  }) {
    return appViewClient.fetchThread(
      includeEngagement: false,
      viewerDid: account?.did,
      threadId: threadId,
      cursor: cursor,
      limit: limit,
      minTrustTier: minTrustTier,
    );
  }

  Future<AppViewTimelinePage> fetchBoardFeed({
    required String boardId,
    int? cursor,
    int limit = 50,
    String sort = 'chronological',
    int minTrustTier = 0,
  }) => appViewClient.fetchBoardFeed(
    includeEngagement: false,
    viewerDid: account?.did,
    boardId: boardId,
    cursor: cursor,
    limit: limit,
    sort: sort,
    minTrustTier: minTrustTier,
  );

  Future<AppViewTimelinePage> search({required String query, int limit = 20}) =>
      appViewClient.search(
        includeEngagement: false,
        query: query,
        limit: limit,
        viewerDid: account?.did,
      );

  int _engagementGeneration = 0;
  Future<List<AppViewTimelineItem>> fetchEngagement(
    List<AppViewTimelineItem> items,
  ) async {
    final did = account?.did;
    final generation = _engagementGeneration;
    final result = await appViewClient.fetchEngagement(items, viewerDid: did);
    if (did != account?.did || generation != _engagementGeneration) {
      throw StateError('Stale engagement response');
    }
    return result;
  }

  Future<List<Map<String, dynamic>>> fetchPublicBoards() {
    return _forumHostClient.listHostedBoards();
  }

  Future<List<Map<String, dynamic>>> fetchBoardAuditLog(
    String boardId, {
    int limit = 50,
  }) {
    return relayClient.fetchBoardAuditLog(boardId: boardId, limit: limit);
  }

  // --- Write Plane (Relay V3 Server-Signed JSON API) ---

  Future<V3ContentReceipt> createPersonalPost({
    required String type,
    required String content,
    String title = '',
    String? idempotencyKey,
    String? draftId,
    int? draftRevision,
  }) {
    if (!const {'murmur', 'note'}.contains(type) ||
        content.trim().isEmpty ||
        (type == 'note' && title.trim().isEmpty)) {
      throw ArgumentError(
        'A public note/murmur requires content and a note title',
      );
    }
    return _authenticated(
      (token) => relayClient.writeContent(
        sessionToken: token,
        entityType: type,
        action: 'insert',
        idempotencyKey: idempotencyKey,
        expectedAuthorDid: (idempotencyKey != null || draftId != null)
            ? account?.did
            : null,
        draftId: draftId,
        draftRevision: draftRevision,
        payload: {
          'content': content,
          if (type == 'note') 'title': title,
          'visibility': 'public',
          'createdAt': DateTime.now().toUtc().toIso8601String(),
        },
      ),
    );
  }

  Future<V3ContentReceipt> createThread({
    required String boardId,
    required String title,
    required String content,
    String? threadId,
    String? idempotencyKey,
    String? draftId,
    int? draftRevision,
  }) {
    return _authenticated((token) async {
      return relayClient.writeContent(
        sessionToken: token,
        entityType: 'thread',
        entityId: threadId,
        action: 'insert',
        idempotencyKey: idempotencyKey,
        expectedAuthorDid: (idempotencyKey != null || draftId != null)
            ? account?.did
            : null,
        draftId: draftId,
        draftRevision: draftRevision,
        payload: {
          'boardId': boardId,
          'title': title,
          'content': content,
          'createdAt': DateTime.now().toUtc().toIso8601String(),
        },
      );
    });
  }

  Future<V3ContentReceipt> createReply({
    required String boardId,
    required String threadId,
    required String content,
    String? postId,
    String? idempotencyKey,
    String? draftId,
    int? draftRevision,
  }) {
    return _authenticated((token) async {
      return relayClient.writeContent(
        sessionToken: token,
        entityType: 'post',
        entityId: postId,
        action: 'insert',
        idempotencyKey: idempotencyKey,
        expectedAuthorDid: (idempotencyKey != null || draftId != null)
            ? account?.did
            : null,
        draftId: draftId,
        draftRevision: draftRevision,
        payload: {
          'boardId': boardId,
          'threadId': threadId,
          'content': content,
          'createdAt': DateTime.now().toUtc().toIso8601String(),
        },
      );
    });
  }

  Future<Map<String, dynamic>> createBoard({
    required String title,
    String description = '',
    List<String> tags = const [],
    int minPostTier = 1,
  }) async {
    return _authenticated((token) async {
      final proof = await integrityService.obtainProof(
        action: 'create_board',
        fetchChallenge: (platform, action) => relayClient
            .issueIntegrityChallenge(platform: platform, action: action),
      );

      _assertCurrent(token);
      return relayClient.createBoard(
        sessionToken: token,
        title: title,
        description: description,
        tags: tags,
        minPostTier: minPostTier,
        integrity: proof,
      );
    });
  }

  /// One-shot writes: transport failures/conflicts never replay automatically.
  Future<V3ContentReceipt> publishContent({
    required String entityType,
    required Map<String, dynamic> payload,
    String? entityId,
    String? idempotencyKey,
    String? draftId,
    int? draftRevision,
  }) => _authenticated(
    (token) => relayClient.writeContent(
      sessionToken: token,
      entityType: entityType,
      entityId: entityId,
      action: 'insert',
      idempotencyKey: idempotencyKey,
      expectedAuthorDid: (idempotencyKey != null || draftId != null)
          ? account?.did
          : null,
      draftId: draftId,
      draftRevision: draftRevision,
      payload: payload,
    ),
  );

  /// Replaces or removes one signed reaction using the current publication.
  Future<V3ContentReceipt> setReaction({
    required AppViewTimelineItem target,
    required String? reactionType,
    Map<String, dynamic>? current,
  }) => _authenticated((token) {
    if (reactionType != null &&
        !const ['thumbsUp', 'happy', 'sad', 'angry'].contains(reactionType)) {
      throw ArgumentError.value(reactionType, 'reactionType');
    }
    if (current != null && current['authorDid'] != account?.did) {
      throw StateError('Reaction belongs to another account');
    }
    if (current != null &&
        ((current['id'] as String? ?? '').isEmpty ||
            current['revision'] == null)) {
      throw StateError('Current reaction revision required');
    }
    if (reactionType == null && current == null) {
      throw StateError('No reaction to remove');
    }
    _engagementGeneration++;
    return relayClient.writeContent(
      sessionToken: token,
      entityType: 'reaction',
      entityId: current?['id'] as String?,
      action: current == null
          ? 'insert'
          : reactionType == null
          ? 'delete'
          : 'update',
      expectedRevision: current?['revision'],
      payload: {
        'targetType': target.entityType,
        'targetId': target.entityId,
        if (reactionType != null) 'reactionType': reactionType,
      },
    );
  });

  Future<V3ContentReceipt> updateContent({
    required String entityType,
    required String entityId,
    required int expectedRevision,
    required Map<String, dynamic> payload,
  }) => _authenticated(
    (token) => relayClient.writeContent(
      sessionToken: token,
      entityType: entityType,
      entityId: entityId,
      action: 'update',
      expectedRevision: expectedRevision,
      payload: payload,
    ),
  );

  Future<V3ContentReceipt> deleteContent({
    required String entityType,
    required String entityId,
    required int expectedRevision,
  }) => _authenticated(
    (token) => relayClient.writeContent(
      sessionToken: token,
      entityType: entityType,
      entityId: entityId,
      action: 'delete',
      expectedRevision: expectedRevision,
      payload: const {},
    ),
  );

  Future<Map<String, dynamic>> fetchContent({
    required String entityType,
    required String entityId,
  }) => relayClient.fetchContent(entityType: entityType, entityId: entityId);

  Future<Map<String, dynamic>> vote({
    required String boardId,
    required String pollId,
    required String optionId,
  }) => _authenticated(
    (token) => relayClient.vote(
      sessionToken: token,
      boardId: boardId,
      pollId: pollId,
      optionId: optionId,
    ),
  );

  // --- Phase 2 / V3.1: Progressive Trust Verification & Silent Wallet ---

  Future<V3OAuthStartResult> startOAuthVerification({
    required String provider,
    required String redirectUri,
  }) async {
    return _authenticated((token) async {
      final proof = await integrityService.obtainProof(
        action: 'bind_oauth',
        fetchChallenge: (platform, action) => relayClient
            .issueIntegrityChallenge(platform: platform, action: action),
      );
      _assertCurrent(token);
      final started = await verificationClient.startOAuthVerification(
        sessionToken: token,
        provider: provider,
        redirectUri: redirectUri,
        integrity: proof,
      );
      _assertCurrent(token);
      final uri = Uri.tryParse(started.authorizeUrl);
      final expectedPath = provider == 'google'
          ? '/o/oauth2/v2/auth'
          : '/login/oauth/authorize';
      final expectedHost = {
        'google': 'accounts.google.com',
        'github': 'github.com',
      }[provider];
      final expires = started.expiresAt;
      if (started.state.isEmpty ||
          started.provider != provider ||
          expires == null ||
          !expires.isAfter(DateTime.now().toUtc()) ||
          expires.isAfter(
            DateTime.now().toUtc().add(const Duration(minutes: 15)),
          ) ||
          uri == null ||
          uri.scheme != 'https' ||
          uri.host != expectedHost ||
          uri.path != expectedPath ||
          uri.userInfo.isNotEmpty ||
          uri.hasFragment ||
          uri.hasPort ||
          uri.queryParametersAll['state']?.length != 1 ||
          uri.queryParameters['state'] != started.state ||
          uri.queryParametersAll['redirect_uri']?.length != 1 ||
          uri.queryParameters['redirect_uri'] != redirectUri ||
          uri.queryParameters['response_type'] != 'code' ||
          uri.queryParameters['code_challenge_method'] != 'S256') {
        throw const V3RelayException(
          statusCode: 502,
          error: 'invalid_oauth_response',
        );
      }
      await _persistOAuthPending({
        'provider': provider,
        'state': started.state,
        'expires_at': expires.toUtc().toIso8601String(),
        'redirect_uri': redirectUri,
        'session_id': _session!.sessionId,
        'account_did': _session!.account.did,
      });
      _assertCurrent(token);
      _pendingOAuth = (start: started, redirectUri: redirectUri, token: token);
      return started;
    });
  }

  Future<V3VerificationResult> completeOAuthVerification({
    required String provider,
    required String code,
    required String state,
    String? redirectUri,
    bool allowTransfer = false,
  }) async {
    return _authenticated((token) async {
      final pending = _pendingOAuth;
      if (pending == null ||
          pending.token != token ||
          pending.start.state != state ||
          pending.start.provider != provider ||
          (redirectUri != null && redirectUri != pending.redirectUri) ||
          (pending.start.expiresAt != null &&
              !DateTime.now().toUtc().isBefore(pending.start.expiresAt!))) {
        throw const V3RelayException(
          statusCode: 400,
          error: 'oauth_state_mismatch',
        );
      }
      _pendingOAuth = null; // single use, including failed/cancelled exchanges
      await _persistOAuthPending(null);
      _assertCurrent(token);
      if (allowTransfer) {
        throw const V3RelayException(
          statusCode: 422,
          error: 'oauth_transfer_unsupported',
        );
      }
      final res = await verificationClient.completeOAuthVerification(
        sessionToken: token,
        provider: provider,
        code: code,
        state: state,
        redirectUri: pending.redirectUri,
        allowTransfer: allowTransfer,
      );
      if (!res.verified) {
        throw const V3RelayException(
          statusCode: 502,
          error: 'verification_not_accepted',
        );
      }
      await _updateCachedAccount(res.account, expectedToken: token);
      return res;
    });
  }

  Future<void> launchOAuthVerification({required String provider}) async {
    final started = await startOAuthVerification(
      provider: provider,
      redirectUri: oauthRedirectUri,
    );
    final handoff = Uri.parse(oauthRedirectUri).replace(
      path: '/oauth/native',
      fragment: Uri(
        queryParameters: {
          'authorize_url': started.authorizeUrl,
          'state': started.state,
          'expires': started.expiresAt!.millisecondsSinceEpoch.toString(),
        },
      ).query,
    );
    try {
      if (!await _openExternalUrl(handoff)) {
        throw const V3RelayException(
          statusCode: 503,
          error: 'oauth_browser_unavailable',
        );
      }
    } catch (_) {
      _pendingOAuth = null;
      await _persistOAuthPending(null);
      rethrow;
    }
  }

  Future<bool> handleOAuthCallback(Uri uri) async {
    final callback = Uri.parse(oauthAppCallbackUri);
    if (uri.scheme != callback.scheme ||
        uri.host != callback.host ||
        uri.path != callback.path ||
        uri.hasPort ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment) {
      return false;
    }
    final pending = _pendingOAuth;
    if (pending == null ||
        uri.queryParametersAll['state']?.length != 1 ||
        uri.queryParameters['state'] != pending.start.state) {
      throw const V3RelayException(
        statusCode: 400,
        error: 'oauth_state_mismatch',
      );
    }
    if (uri.queryParametersAll['error']?.length != null &&
        (uri.queryParametersAll['error']!.length != 1 ||
            uri.queryParameters.containsKey('code'))) {
      throw const V3RelayException(
        statusCode: 400,
        error: 'oauth_state_mismatch',
      );
    }
    if (uri.queryParameters.containsKey('error')) {
      _pendingOAuth = null;
      await _persistOAuthPending(null);
      throw const V3RelayException(
        statusCode: 400,
        error: 'oauth_authorization_cancelled',
      );
    }
    if (uri.queryParametersAll['code']?.length != 1 ||
        ((uri.queryParameters['code'] ?? '').isEmpty ||
            uri.queryParameters['code']!.length > 4096)) {
      throw const V3RelayException(
        statusCode: 400,
        error: 'oauth_code_required',
      );
    }
    await completeOAuthVerification(
      provider: pending.start.provider,
      code: uri.queryParameters['code']!,
      state: pending.start.state,
    );
    return true;
  }

  Future<V3SmsStartResult> startSmsVerification({required String phone}) async {
    return _authenticated((token) async {
      final proof = await integrityService.obtainProof(
        action: 'bind_phone',
        fetchChallenge: (platform, action) => relayClient
            .issueIntegrityChallenge(platform: platform, action: action),
      );
      _assertCurrent(token);
      return verificationClient.startSmsVerification(
        sessionToken: token,
        phone: phone,
        integrity: proof,
      );
    });
  }

  Future<V3VerificationResult> completeSmsVerification({
    required String challengeId,
    required String code,
    bool allowTransfer = false,
  }) async {
    return _authenticated((token) async {
      final res = await verificationClient.completeSmsVerification(
        sessionToken: token,
        challengeId: challengeId,
        code: code,
        allowTransfer: allowTransfer,
      );
      if (!res.verified) {
        throw const V3RelayException(
          statusCode: 502,
          error: 'verification_not_accepted',
        );
      }
      await _updateCachedAccount(res.account, expectedToken: token);
      return res;
    });
  }

  /// Explicit third-level verification. Raw chip/access data stays in memory;
  /// only the challenge-bound anonymous proof crosses the network boundary.
  /// The entire scan/prove/submit operation belongs to the initiating session.
  Future<V3VerificationResult> verifyPassport({
    required PassportAccessData accessData,
    NfcPassportReader reader = const PlatformNfcPassportReader(),
    ZkpProver? prover,
    ZkpSrsProvider? srsProvider,
    void Function(V3PassportStage)? onStage,
    bool Function()? isCancelled,
  }) async {
    final token = _requireSessionToken();
    final did = account!.did;
    final epoch = _epoch;
    void check() {
      _checkEpoch(epoch);
      _assertCurrent(token);
      if (isCancelled?.call() == true) {
        throw const V3RelayException(
          statusCode: 400,
          error: 'passport_cancelled',
        );
      }
    }

    accessData.validate();
    check();
    if (!await reader.isAvailable()) {
      throw const V3RelayException(
        statusCode: 503,
        error: 'passport_nfc_unavailable',
      );
    }
    check();
    onStage?.call(V3PassportStage.scanning);
    PassportData? scanned;
    bool scanFailed = false;
    await reader.scan(
      accessData: accessData,
      onPassportRead: (value) => scanned = value,
      onError: (_) => scanFailed = true,
    );
    check();
    final passport = scanned;
    if (scanFailed || passport == null) {
      throw const V3RelayException(
        statusCode: 400,
        error: 'passport_nfc_read_failed',
      );
    }
    if (!passport.sodSignatureVerified ||
        !passport.dataGroupHashesVerified ||
        !passport.countrySigningCertificateVerified) {
      throw const V3RelayException(
        statusCode: 400,
        error: 'passport_chip_untrusted',
      );
    }
    final srs = srsProvider ?? ZkPassportSrsService();
    final localProver = prover ?? ZkpProverImpl(srsProvider: srs);
    if (prover == null) {
      onStage?.call(V3PassportStage.preparing);
      await srs.acquire();
      check();
    }
    onStage?.call(V3PassportStage.proving);
    final challenge = await requestPassportChallenge();
    check();
    if (challenge.challengeId.isEmpty ||
        challenge.nonce.isEmpty ||
        challenge.circuitVersion != ZkpProof.kCircuitVersion ||
        !DateTime.now().toUtc().isBefore(challenge.expiresAt)) {
      throw const V3RelayException(
        statusCode: 400,
        error: 'invalid_passport_challenge',
      );
    }
    final proof = await localProver.prove(
      passport: passport,
      challenge: ZkpChallengeBinding(
        challengeId: challenge.challengeId,
        nonce: challenge.nonce,
        did: did,
        issuer: challenge.issuer,
        scope: challenge.scope,
      ),
    );
    check();
    final envelope = jsonDecode(proof.proofHex);
    if (envelope is! Map) {
      throw const V3RelayException(
        statusCode: 400,
        error: 'invalid_passport_proof',
      );
    }
    onStage?.call(V3PassportStage.submitting);
    check();
    return completePassportVerification(
      proofEnvelope: {
        'proof_envelope': envelope,
        'challenge_id': challenge.challengeId,
        'challenge_nonce': challenge.nonce,
        'challenge_issuer': challenge.issuer,
        'challenge_scope': challenge.scope,
        'nationality': passport.nationality,
        'circuit_version': ZkpProof.kCircuitVersion,
        'verification_key_hash': 'sha256:${proof.vkHash}',
      },
    );
  }

  Future<V3PassportChallenge> requestPassportChallenge() {
    return _authenticated((token) async {
      return verificationClient.requestPassportChallenge(sessionToken: token);
    });
  }

  Future<V3VerificationResult> completePassportVerification({
    required Map<String, dynamic> proofEnvelope,
    bool allowTransfer = false,
  }) async {
    return _authenticated((token) async {
      final proof = await integrityService.obtainProof(
        action: 'verify_document',
        fetchChallenge: (platform, action) => relayClient
            .issueIntegrityChallenge(platform: platform, action: action),
      );
      _assertCurrent(token);
      final res = await verificationClient.completePassportVerification(
        sessionToken: token,
        proofEnvelope: proofEnvelope,
        integrity: proof,
        allowTransfer: allowTransfer,
      );
      if (!res.verified) {
        throw const V3RelayException(
          statusCode: 502,
          error: 'verification_not_accepted',
        );
      }
      await _updateCachedAccount(res.account, expectedToken: token);
      if (res.verified && res.silentCredentials.isNotEmpty) {
        try {
          await silentWalletStore.saveCredentials(
            res.silentCredentials,
            coreOrigin: relayClient.baseUrl,
            accountDid: res.account.did,
          );
          walletStorageWarning = null;
        } catch (_) {
          // Server qualifications remain effective even if local VC storage fails.
          walletStorageWarning = 'credential_storage_failed';
        }
        _notify();
      }
      return res;
    });
  }

  Future<List<Map<String, dynamic>>> loadSilentCredentials() async {
    if (!isAuthenticated) return const [];
    final did = account!.did;
    final epoch = _epoch;
    final credentials = await silentWalletStore.loadAll(
      coreOrigin: relayClient.baseUrl,
      accountDid: did,
    );
    return epoch == _epoch && account?.did == did ? credentials : const [];
  }

  Future<void> _updateCachedAccount(
    V3AccountState updated, {
    required String expectedToken,
  }) async {
    _assertCurrent(expectedToken);
    if (updated.did != _session!.account.did) {
      throw const V3RelayException(statusCode: 502, error: 'account_mismatch');
    }
    final current = _session;
    if (current == null) return;
    _accountVersion++;
    _session = V3SessionState(
      sessionId: current.sessionId,
      sessionToken: current.sessionToken,
      account: updated,
      integrityPlatform: current.integrityPlatform,
      expiresAt: current.expiresAt,
    );
    qualificationsCurrent = true;
    await _persistSession();
    _notify();
  }

  String _requireSessionToken() {
    final current = _session;
    if (current == null || current.isExpired) {
      if (current != null) unawaited(_clearSession().catchError((Object _) {}));
      throw const V3RelayException(
        statusCode: 401,
        error: 'hosted_session_required',
        detail: 'Sign in first to perform write actions.',
      );
    }
    if (!current.account.isHostedCustody) {
      throw const V3RelayException(
        statusCode: 403,
        error: 'self_custody_required',
      );
    }
    return current.sessionToken;
  }

  @override
  void dispose() {
    _disposed = true;
    safety.removeListener(_notify);
    safety.dispose();
    _epoch++;
    _expiryTimer?.cancel();
    _pendingOAuth = null;
    relayClient.close();
    appViewClient.close();
    _forumHostClient.close();
    verificationClient.close();
    super.dispose();
  }
}

enum V3PassportStage { scanning, preparing, proving, submitting }

class V3UndecryptableDraftsException implements Exception {
  const V3UndecryptableDraftsException({this.count = 0});
  final int count;
}
