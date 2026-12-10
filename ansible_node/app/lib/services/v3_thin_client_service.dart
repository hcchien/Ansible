import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:ansible_domain/ansible_domain.dart';
import 'package:ansible_vc/ansible_vc.dart';
import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_view_timeline_client.dart';
import 'client_integrity_service.dart';
import 'forum_host_client.dart';
import 'webauthn_platform.dart';
import 'zkpassport_srs_service.dart';
import 'v3_relay_client.dart';
import 'v3_session_store.dart';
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
    String? clientTypeOverride,
    Future<bool> Function(Uri)? openExternalUrl,
  }) : _forumHostClient =
           forumHostClient ?? ForumHostClient(baseUrl: relayClient.baseUrl),
       verificationClient =
           verificationClient ??
           V3VerificationClient(baseUrl: relayClient.baseUrl),
       _webAuthnPlatform = webAuthnPlatform ?? NativeWebAuthnPlatform(),
       silentWalletStore = silentWalletStore ?? V3SilentWalletStore(),
       _clientTypeOverride = clientTypeOverride,
       _openExternalUrl =
           openExternalUrl ??
           ((uri) => launchUrl(uri, mode: LaunchMode.externalApplication)) {
    sessionStore.bindToOrigin(relayClient.baseUrl);
    if (Uri.parse(appViewClient.baseUrl).origin !=
            Uri.parse(relayClient.baseUrl).origin ||
        _forumHostClient.baseUri.origin !=
            Uri.parse(relayClient.baseUrl).origin ||
        Uri.parse(this.verificationClient.baseUrl).origin !=
            Uri.parse(relayClient.baseUrl).origin) {
      throw ArgumentError(
        'V3 reads, writes and qualification handoffs must use the same Core',
      );
    }
  }

  final V3RelayClient relayClient;
  final AppViewTimelineClient appViewClient;
  final ClientIntegrityService integrityService;
  final V3SessionStore sessionStore;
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
  static const oauthRedirectUri = 'elix://oauth/callback';

  V3SessionState? get session => _session;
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
    return ++_epoch;
  }

  Future<V3SessionState> _acceptSession(V3SessionState next, int epoch) async {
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
    _scheduleExpiry();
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
    _scheduleExpiry();
    if (stored != null) await refreshAccount();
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

  Future<void> logout() async {
    final current = _session;
    try {
      await _clearSession();
    } finally {
      if (current != null) {
        try {
          await relayClient.logout(sessionToken: current.sessionToken);
        } catch (_) {}
      }
    }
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
      cursor: cursor,
      limit: limit,
      sort: sort,
      minTrustTier: minTrustTier,
    );
  }

  Future<AppViewTimelinePage> fetchHomeFeed({
    int? cursor,
    int limit = 50,
    String sort = 'chronological',
    int minTrustTier = 0,
  }) {
    final current = _session;
    if (!isAuthenticated) {
      return fetchExploreFeed(
        cursor: cursor,
        limit: limit,
        sort: sort,
        minTrustTier: minTrustTier,
      );
    }
    return appViewClient.fetchHome(
      readerDid: current!.account.did,
      sort: sort,
      minTrustTier: minTrustTier,
      cursor: cursor,
      limit: limit,
    );
  }

  Future<AppViewTimelinePage> fetchThread(
    String threadId, {
    int? cursor,
    int limit = 100,
    int minTrustTier = 0,
  }) {
    return appViewClient.fetchThread(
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
    boardId: boardId,
    cursor: cursor,
    limit: limit,
    sort: sort,
    minTrustTier: minTrustTier,
  );

  Future<AppViewTimelinePage> search({required String query, int limit = 20}) =>
      appViewClient.search(query: query, limit: limit);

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

  Future<V3ContentReceipt> createThread({
    required String boardId,
    required String title,
    required String content,
    String? threadId,
  }) {
    return _authenticated((token) async {
      return relayClient.writeContent(
        sessionToken: token,
        entityType: 'thread',
        entityId: threadId,
        action: 'insert',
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
  }) {
    return _authenticated((token) async {
      return relayClient.writeContent(
        sessionToken: token,
        entityType: 'post',
        entityId: postId,
        action: 'insert',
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
  }) => _authenticated(
    (token) => relayClient.writeContent(
      sessionToken: token,
      entityType: entityType,
      entityId: entityId,
      action: 'insert',
      payload: payload,
    ),
  );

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

  Future<V3DraftHandoff> pollDraftHandoff(String handoffId) => _authenticated(
    (token) => verificationClient.pollDraftHandoff(
      sessionToken: token,
      handoffId: handoffId,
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
      if (started.state.isEmpty || started.provider != provider) {
        throw const V3RelayException(
          statusCode: 502,
          error: 'invalid_oauth_response',
        );
      }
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
    String? handoffId,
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
      final res = await verificationClient.completeOAuthVerification(
        sessionToken: token,
        provider: provider,
        code: code,
        state: state,
        redirectUri: pending.redirectUri,
        allowTransfer: allowTransfer,
        handoffId: handoffId,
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
    final uri = Uri.parse(started.authorizeUrl);
    final expectedHost = {
      'google': 'accounts.google.com',
      'github': 'github.com',
    }[provider];
    if (uri.scheme != 'https' ||
        uri.host != expectedHost ||
        uri.userInfo.isNotEmpty) {
      _pendingOAuth = null;
      throw const V3RelayException(
        statusCode: 502,
        error: 'invalid_oauth_authorize_url',
      );
    }
    try {
      if (!await _openExternalUrl(uri)) {
        throw const V3RelayException(
          statusCode: 503,
          error: 'oauth_browser_unavailable',
        );
      }
    } catch (_) {
      _pendingOAuth = null;
      rethrow;
    }
  }

  Future<bool> handleOAuthCallback(Uri uri) async {
    final callback = Uri.parse(oauthRedirectUri);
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
    if (uri.queryParameters.containsKey('error')) {
      _pendingOAuth = null;
      throw const V3RelayException(
        statusCode: 400,
        error: 'oauth_authorization_cancelled',
      );
    }
    if (uri.queryParametersAll['code']?.length != 1 ||
        (uri.queryParameters['code'] ?? '').isEmpty) {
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
    String? handoffId,
  }) async {
    return _authenticated((token) async {
      final res = await verificationClient.completeSmsVerification(
        sessionToken: token,
        challengeId: challengeId,
        code: code,
        allowTransfer: allowTransfer,
        handoffId: handoffId,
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
    String? handoffId,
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
      handoffId: handoffId,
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
    String? handoffId,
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
        handoffId: handoffId,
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

  Future<V3DraftHandoff> createDraftHandoff({
    required String boardId,
    required String entityType,
    required int requiredTier,
    required Map<String, dynamic> payload,
    required bool stagingDisclosed,
  }) {
    return _authenticated((token) async {
      return verificationClient.createDraftHandoff(
        sessionToken: token,
        boardId: boardId,
        entityType: entityType,
        requiredTier: requiredTier,
        payload: payload,
        stagingDisclosed: stagingDisclosed,
      );
    });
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
