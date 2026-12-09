import 'dart:io' show Platform;

import 'package:ansible_domain/ansible_domain.dart';
import 'package:flutter/foundation.dart';

import 'app_view_timeline_client.dart';
import 'client_integrity_service.dart';
import 'forum_host_client.dart';
import 'v3_relay_client.dart';
import 'v3_session_store.dart';
import 'v3_verification_client.dart';

/// Stateless Thin-Client orchestrator for Ansible / Elix V3 Phase 1.
///
/// Architectural guarantees (Constitution V2.0 + ARCHITECTURE_AND_ROADMAP_V3):
///   * **Read Plane:** Fetches timelines, threads, and public boards directly
///     from AppView / Forum Host REST APIs into memory — ZERO Drift/SQLite
///     business storage or Delta Sync.
///   * **Write & Auth Plane:** Authenticates via P0 `ClientIntegrityService`
///     (App Attest / Play Integrity) + Keychain/Keystore session token, and
///     submits plain JSON ops to Relay (`POST /api/v3/ops`) where Relay signs
///     canonical `did:elix` ops (`hosted_custody`) — ZERO Rust FFI signing.
///   * **No VC Wallet:** Reads account `trust_tier` (`0` / `1` / `2`) directly
///     from `/api/v3/auth/me`.
class V3ThinClientService extends ChangeNotifier {
  V3ThinClientService({
    required this.relayClient,
    required this.appViewClient,
    required this.integrityService,
    required this.sessionStore,
    ForumHostClient? forumHostClient,
    V3VerificationClient? verificationClient,
    String? clientTypeOverride,
  }) : _forumHostClient =
           forumHostClient ?? ForumHostClient(baseUrl: relayClient.baseUrl),
       verificationClient =
           verificationClient ??
           V3VerificationClient(baseUrl: relayClient.baseUrl),
       _clientTypeOverride = clientTypeOverride;

  final V3RelayClient relayClient;
  final AppViewTimelineClient appViewClient;
  final ClientIntegrityService integrityService;
  final V3SessionStore sessionStore;
  final ForumHostClient _forumHostClient;
  final V3VerificationClient verificationClient;
  final String? _clientTypeOverride;

  V3SessionState? _session;

  V3SessionState? get session => _session;
  V3AccountState? get account => _session?.account;
  bool get isAuthenticated => _session != null && !_session!.isExpired;
  V3TrustTier get trustTier => _session?.account.trustTier ?? V3TrustTier.lv0Guest;

  String get _clientType {
    if (_clientTypeOverride != null) return _clientTypeOverride;
    if (kIsWeb) return 'web';
    if (Platform.isIOS) return 'ios';
    if (Platform.isAndroid) return 'android';
    return 'web';
  }

  /// Restores an existing Keychain/Keystore session and refreshes `trust_tier`
  /// from Relay (`GET /api/v3/auth/me`). Never reads Drift/SQLite.
  Future<V3SessionState?> restoreSession() async {
    final stored = await sessionStore.load();
    if (stored == null) {
      _session = null;
      notifyListeners();
      return null;
    }

    try {
      final refreshedAccount = await relayClient.me(
        sessionToken: stored.sessionToken,
      );
      _session = V3SessionState(
        sessionId: stored.sessionId,
        sessionToken: stored.sessionToken,
        account: refreshedAccount,
        integrityPlatform: stored.integrityPlatform,
        expiresAt: stored.expiresAt,
      );
      await sessionStore.save(_session!);
    } on V3RelayException catch (error) {
      if (error.isUnauthorized) {
        await sessionStore.clear();
        _session = null;
      } else {
        _session = stored;
      }
    } catch (_) {
      _session = stored;
    }

    notifyListeners();
    return _session;
  }

  /// Registers a new V3 `hosted_custody` account (`Lv.0`) gated by P0
  /// `ClientIntegrityService`.
  Future<V3SessionState> registerHostedAccount({
    required String handle,
    required String authMethod,
    required String authSubject,
  }) async {
    final proof = await integrityService.obtainProof(
      action: 'auth_register',
      fetchChallenge: (platform, action) => relayClient.issueIntegrityChallenge(
        platform: platform,
        action: action,
      ),
    );

    final created = await relayClient.register(
      handle: handle,
      authMethod: authMethod,
      authSubject: authSubject,
      clientType: _clientType,
      integrity: proof,
    );
    _session = created;
    await sessionStore.save(created);
    notifyListeners();
    return created;
  }

  /// Logs into an existing V3 `hosted_custody` account gated by P0
  /// `ClientIntegrityService`.
  Future<V3SessionState> loginHostedAccount({
    required String authMethod,
    required String authSubject,
  }) async {
    final proof = await integrityService.obtainProof(
      action: 'auth_login',
      fetchChallenge: (platform, action) => relayClient.issueIntegrityChallenge(
        platform: platform,
        action: action,
      ),
    );

    final loggedIn = await relayClient.login(
      authMethod: authMethod,
      authSubject: authSubject,
      clientType: _clientType,
      integrity: proof,
    );
    _session = loggedIn;
    await sessionStore.save(loggedIn);
    notifyListeners();
    return loggedIn;
  }

  Future<void> logout() async {
    final current = _session;
    if (current != null) {
      try {
        await relayClient.logout(sessionToken: current.sessionToken);
      } catch (_) {}
    }
    _session = null;
    await sessionStore.clear();
    notifyListeners();
  }

  // --- Read Plane (Direct AppView REST API — Zero Local Storage) ---

  Future<AppViewTimelinePage> fetchExploreFeed({int? cursor, int limit = 50}) {
    return appViewClient.fetchExplore(cursor: cursor, limit: limit);
  }

  Future<AppViewTimelinePage> fetchHomeFeed({int? cursor, int limit = 50}) {
    final current = _session;
    if (current == null) {
      return fetchExploreFeed(cursor: cursor, limit: limit);
    }
    return appViewClient.fetchHome(
      readerDid: current.account.did,
      cursor: cursor,
      limit: limit,
    );
  }

  Future<AppViewTimelinePage> fetchThread(
    String threadId, {
    int? cursor,
    int limit = 100,
  }) {
    return appViewClient.fetchThread(
      threadId: threadId,
      cursor: cursor,
      limit: limit,
    );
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

  Future<V3OpReceipt> createThread({
    required String boardId,
    required String title,
    required String content,
    String? threadId,
  }) {
    final token = _requireSessionToken();
    return relayClient.submitOp(
      sessionToken: token,
      entityType: 'thread',
      entityId: threadId,
      opType: 'insert',
      payload: {
        'boardId': boardId,
        'title': title,
        'content': content,
        'createdAt': DateTime.now().toUtc().toIso8601String(),
      },
    );
  }

  Future<V3OpReceipt> createReply({
    required String boardId,
    required String threadId,
    required String content,
    String? postId,
  }) {
    final token = _requireSessionToken();
    return relayClient.submitOp(
      sessionToken: token,
      entityType: 'post',
      entityId: postId,
      opType: 'insert',
      payload: {
        'boardId': boardId,
        'threadId': threadId,
        'content': content,
        'createdAt': DateTime.now().toUtc().toIso8601String(),
      },
    );
  }

  Future<Map<String, dynamic>> createBoard({
    required String title,
    String description = '',
    List<String> tags = const [],
    int minPostTier = 1,
  }) async {
    final token = _requireSessionToken();
    final proof = await integrityService.obtainProof(
      action: 'create_board',
      fetchChallenge: (platform, action) => relayClient.issueIntegrityChallenge(
        platform: platform,
        action: action,
      ),
    );

    return relayClient.createBoard(
      sessionToken: token,
      title: title,
      description: description,
      tags: tags,
      minPostTier: minPostTier,
      integrity: proof,
    );
  }

  // --- Phase 2: Progressive Trust Verification & Cross-Device Draft Handoff ---

  Future<V3SmsStartResult> startSmsVerification({required String phone}) async {
    final token = _requireSessionToken();
    final proof = await integrityService.obtainProof(
      action: 'bind_phone',
      fetchChallenge: (platform, action) => relayClient.issueIntegrityChallenge(
        platform: platform,
        action: action,
      ),
    );
    return verificationClient.startSmsVerification(
      sessionToken: token,
      phone: phone,
      integrity: proof,
    );
  }

  Future<V3VerificationResult> completeSmsVerification({
    required String challengeId,
    required String code,
    bool allowTransfer = false,
    String? handoffId,
  }) async {
    final token = _requireSessionToken();
    final res = await verificationClient.completeSmsVerification(
      sessionToken: token,
      challengeId: challengeId,
      code: code,
      allowTransfer: allowTransfer,
      handoffId: handoffId,
    );
    await _updateCachedAccount(res.account);
    return res;
  }

  Future<V3VerificationResult> completePassportVerification({
    required Map<String, dynamic> proofEnvelope,
    bool allowTransfer = false,
    String? handoffId,
  }) async {
    final token = _requireSessionToken();
    final proof = await integrityService.obtainProof(
      action: 'verify_document',
      fetchChallenge: (platform, action) => relayClient.issueIntegrityChallenge(
        platform: platform,
        action: action,
      ),
    );
    final res = await verificationClient.completePassportVerification(
      sessionToken: token,
      proofEnvelope: proofEnvelope,
      integrity: proof,
      allowTransfer: allowTransfer,
      handoffId: handoffId,
    );
    await _updateCachedAccount(res.account);
    return res;
  }

  Future<V3DraftHandoff> createDraftHandoff({
    required String boardId,
    required String entityType,
    required int requiredTier,
    required Map<String, dynamic> payload,
    required bool stagingDisclosed,
  }) {
    final token = _requireSessionToken();
    return verificationClient.createDraftHandoff(
      sessionToken: token,
      boardId: boardId,
      entityType: entityType,
      requiredTier: requiredTier,
      payload: payload,
      stagingDisclosed: stagingDisclosed,
    );
  }

  Future<void> _updateCachedAccount(V3AccountState updated) async {
    final current = _session;
    if (current == null) return;
    _session = V3SessionState(
      sessionId: current.sessionId,
      sessionToken: current.sessionToken,
      account: updated,
      integrityPlatform: current.integrityPlatform,
      expiresAt: current.expiresAt,
    );
    await sessionStore.save(_session!);
    notifyListeners();
  }

  String _requireSessionToken() {
    final current = _session;
    if (current == null || current.isExpired) {
      throw const V3RelayException(
        statusCode: 401,
        error: 'hosted_session_required',
        detail: 'Sign in first to perform write actions.',
      );
    }
    return current.sessionToken;
  }
}
