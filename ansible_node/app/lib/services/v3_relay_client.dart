import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/protocol.dart';
import 'client_integrity_service.dart';
import 'v3_report_categories.dart';
import 'v3_safety_state.dart';
import 'v3_session_store.dart';

class V3RelayException implements Exception {
  const V3RelayException({
    required this.statusCode,
    required this.error,
    this.reasonCode,
    this.detail,
    this.fallbackHint,
    this.requiredTrustTier,
    this.currentTrustTier,
    this.missingAttributes = const [],
    this.retryAfter,
  });
  final Duration? retryAfter;

  final int statusCode;
  final String error;
  final String? reasonCode;
  final String? detail;
  final String? fallbackHint;
  final int? requiredTrustTier;
  final int? currentTrustTier;
  final List<String> missingAttributes;

  bool get isPostingTierBlocked =>
      error == 'posting_requires_tier' ||
      error == 'posting_requires_attributes' ||
      error == 'board_creation_requires_tier';
  bool get isIntegrityFailure => error == 'client_integrity_failed';
  bool get isUnauthorized => statusCode == 401;
  bool get isSessionFailure =>
      statusCode == 401 &&
      const {
        'invalid_hosted_session',
        'hosted_session_required',
        'session_expired',
        'invalid_session',
        'hosted_session_changed',
      }.contains(error);

  @override
  String toString() =>
      'V3RelayException($statusCode, $error${reasonCode != null ? '/$reasonCode' : ''}${detail != null ? ': $detail' : ''})';
}

class V3ContentReceipt {
  const V3ContentReceipt({
    required this.accepted,
    required this.publicationId,
    required this.sequence,
    required this.authorDid,
    required this.entityType,
    required this.entityId,
    required this.custodyClass,
    this.revision = 0,
    this.deleted = false,
    this.signature = '',
    this.signatureFormat = '',
    this.publicKeyHex = '',
    this.keyVersion = 0,
    this.signedDocument = const {},
    this.draftDeleted,
    this.draftConflict,
    this.idempotencyReplayed = false,
  });

  final bool accepted;
  final String publicationId;
  final int sequence;
  final String authorDid;
  final String entityType;
  final String entityId;
  final String custodyClass;
  final int revision;
  final bool deleted;
  final String signature;
  final String signatureFormat;
  final String publicKeyHex;
  final int keyVersion;
  final Map<String, dynamic> signedDocument;
  final bool? draftDeleted;
  final bool? draftConflict;
  final bool idempotencyReplayed;

  factory V3ContentReceipt.fromJson(
    Map<String, dynamic> json, {
    bool idempotencyReplayed = false,
  }) {
    return V3ContentReceipt(
      draftDeleted: json['draft_deleted'] as bool?,
      draftConflict: json['draft_conflict'] as bool?,
      idempotencyReplayed: idempotencyReplayed,
      revision: (json['revision'] as num?)?.toInt() ?? 0,
      deleted: json['deleted'] == true,
      signature: json['signature'] as String? ?? '',
      signatureFormat: json['signature_format'] as String? ?? '',
      publicKeyHex: json['public_key_hex'] as String? ?? '',
      keyVersion: (json['key_version'] as num?)?.toInt() ?? 0,
      signedDocument: Map<String, dynamic>.from(
        json['signed_document'] as Map? ?? const {},
      ),
      accepted: json['accepted'] as bool? ?? false,
      publicationId: (json['publication_id'] ?? json['op_id']) as String? ?? '',
      sequence: ((json['sequence'] ?? json['log_id']) as num?)?.toInt() ?? 0,
      authorDid: json['author_did'] as String? ?? '',
      entityType: json['entity_type'] as String? ?? '',
      entityId: json['entity_id'] as String? ?? '',
      custodyClass: json['custody_class'] as String? ?? 'hosted_custody',
    );
  }
}

/// Pure JSON HTTP client for Ansible / Elix V3 Relay Write & Auth Plane.
///
/// Replaces client-side Rust FFI op signing and Drift OpsQueue dispatch with
/// standard session-authenticated JSON requests (`hosted_custody`).
class V3RelayClient {
  V3RelayClient({required this.baseUrl, http.Client? client})
    : _client = client ?? http.Client();

  final String baseUrl;
  final http.Client _client;

  String get _normalizedBase => baseUrl.replaceAll(RegExp(r'/+$'), '');

  void close() => _client.close();

  Future<ClientIntegrityChallenge> issueIntegrityChallenge({
    required String platform,
    required String action,
  }) async {
    final json = await _postJson('/api/v1/integrity/challenges', {
      'platform': platform,
      'action': action,
    });
    return ClientIntegrityChallenge.fromJson(json);
  }

  Future<Map<String, dynamic>> startEmailAuth({
    required String email,
    required String purpose,
    String? handle,
    required ClientIntegrityProof integrity,
  }) => _postJson('/api/v3/auth/email/start', {
    'email': email,
    'purpose': purpose,
    if (handle != null) 'handle': handle,
    'client_integrity': integrity.toJson(),
  });

  Future<V3SessionState> verifyEmailAuth({
    required String email,
    required String challengeId,
    required String code,
    required String clientType,
    required ClientIntegrityProof integrity,
  }) async => _parseAuthSession(
    await _postJson('/api/v3/auth/email/verify', {
      'email': email,
      'challenge_id': challengeId,
      'code': code,
      'client_type': clientType,
      'client_integrity': integrity.toJson(),
    }),
  );

  Future<Map<String, dynamic>> fetchContent({
    required String entityType,
    required String entityId,
  }) async {
    final result = await _getJson(
      '/api/v3/content/${Uri.encodeComponent(entityType)}/${Uri.encodeComponent(entityId)}',
    );
    return Map<String, dynamic>.from(result['content'] as Map? ?? const {});
  }

  /// V3.1 WebAuthn Passkey registration options (supports FaceID / TouchID &
  /// cross-device Hybrid QR Code).
  Future<Map<String, dynamic>> passkeyRegisterOptions({
    required String handle,
  }) {
    return _postJson('/api/v3/auth/passkey/register/options', {
      'handle': handle,
    });
  }

  Future<V3SessionState> passkeyRegisterVerify({
    required String challengeId,
    required Map<String, dynamic> credential,
    required String clientType,
    required ClientIntegrityProof integrity,
    String? label,
  }) async {
    final json = await _postJson('/api/v3/auth/passkey/register/verify', {
      'challenge_id': challengeId,
      'credential': credential,
      if (label != null && label.isNotEmpty) 'label': label,
      'client_type': clientType,
      'client_integrity': integrity.toJson(),
    });
    return _parseAuthSession(json);
  }

  Future<Map<String, dynamic>> passkeyLoginOptions({String? handle}) {
    return _postJson('/api/v3/auth/passkey/login/options', {
      if (handle != null && handle.trim().isNotEmpty) 'handle': handle.trim(),
    });
  }

  Future<V3SessionState> passkeyLoginVerify({
    required String challengeId,
    required Map<String, dynamic> credential,
    required String clientType,
    required ClientIntegrityProof integrity,
  }) async {
    final json = await _postJson('/api/v3/auth/passkey/login/verify', {
      'challenge_id': challengeId,
      'credential': credential,
      'client_type': clientType,
      'client_integrity': integrity.toJson(),
    });
    return _parseAuthSession(json);
  }

  Future<V3AccountState> me({required String sessionToken}) async {
    final json = await _getJson('/api/v3/auth/me', sessionToken: sessionToken);
    return V3AccountState.fromJson(
      Map<String, dynamic>.from(json['account'] as Map? ?? const {}),
    );
  }

  Future<void> logout({required String sessionToken}) async {
    await _postJson(
      '/api/v3/auth/logout',
      const {},
      sessionToken: sessionToken,
    );
  }

  Future<Map<String, dynamic>> notifications({
    required String sessionToken,
    String? cursor,
  }) => _getJson(
    '/api/v3/notifications${cursor == null ? '' : '?cursor=${Uri.encodeQueryComponent(cursor)}'}',
    sessionToken: sessionToken,
  );

  Future<void> registerPush({
    required String sessionToken,
    required String deviceId,
    required String token,
    required String platform,
    required List<String> categories,
  }) async {
    await _postJson('/api/v3/push/tokens', {
      'device_id': deviceId,
      'push_token': token,
      'platform': platform,
      'categories': categories,
    }, sessionToken: sessionToken);
  }

  Future<void> unregisterPush({
    required String sessionToken,
    required String deviceId,
  }) async {
    await _postJson('/api/v3/push/tokens/unregister', {
      'device_id': deviceId,
    }, sessionToken: sessionToken);
  }

  /// Writes signed current content directly. No Op is queued or stored.
  Future<V3ContentReceipt> writeContent({
    required String sessionToken,
    required String entityType,
    required String action,
    required Map<String, dynamic> payload,
    String? entityId,
    Object? expectedRevision,
    String? idempotencyKey,
    String? expectedAuthorDid,
    String? draftId,
    int? draftRevision,
  }) async {
    if (payload.containsKey('visibility') &&
        !['public', 'unlisted'].contains(payload['visibility'])) {
      throw const V3RelayException(
        statusCode: 422,
        error: 'private_content_not_relayable',
      );
    }
    if (!['insert', 'update', 'delete'].contains(action) ||
        (action != 'insert' && (entityId == null || entityId.isEmpty))) {
      throw const V3RelayException(
        statusCode: 422,
        error: 'invalid_content_action',
      );
    }
    // The current Relay also enforces uniqueness by entity ID.
    if (action == 'insert' &&
        idempotencyKey != null &&
        idempotencyKey.isNotEmpty) {
      entityId ??= 'e_$idempotencyKey';
    }
    final path = action == 'insert'
        ? '/api/v3/content'
        : '/api/v3/content/${Uri.encodeComponent(entityType)}/${Uri.encodeComponent(entityId!)}';
    final body = <String, dynamic>{
      if (action == 'insert') 'entity_type': entityType,
      if (action == 'insert' && entityId != null) 'entity_id': entityId,
      'payload': payload,
      if (expectedRevision != null) 'expected_revision': expectedRevision,
      if (expectedAuthorDid != null && expectedAuthorDid.isNotEmpty)
        'expected_author_did': expectedAuthorDid,
      if (action == 'insert' && draftId != null && draftRevision != null) ...{
        'draft_id': draftId.toLowerCase(),
        'draft_revision': draftRevision,
      },
    };
    final request =
        http.Request(
            action == 'insert'
                ? 'POST'
                : action == 'update'
                ? 'PATCH'
                : 'DELETE',
            Uri.parse('$_normalizedBase$path'),
          )
          ..headers.addAll({
            'content-type': 'application/json',
            ..._headers(sessionToken: sessionToken),
            if (action == 'insert' &&
                idempotencyKey != null &&
                idempotencyKey.isNotEmpty)
              'idempotency-key': idempotencyKey,
          })
          ..body = jsonEncode(body);
    final response = await http.Response.fromStream(
      await _client.send(request).timeout(const Duration(seconds: 25)),
    );
    final replayed =
        response.headers.entries
            .where((e) => e.key.toLowerCase() == 'idempotency-replayed')
            .firstOrNull
            ?.value
            .toLowerCase() ==
        'true';
    return V3ContentReceipt.fromJson(
      _decodeOrThrow(response),
      idempotencyReplayed: replayed,
    );
  }

  @Deprecated(
    'Use writeContent; this compatibility method no longer creates Ops.',
  )
  Future<V3ContentReceipt> submitOp({
    required String sessionToken,
    required String entityType,
    required String opType,
    required Map<String, dynamic> payload,
    String? entityId,
    String? opId,
    Object? expectedRevision,
  }) => writeContent(
    sessionToken: sessionToken,
    entityType: entityType,
    action: opType,
    payload: payload,
    entityId: entityId,
    expectedRevision: expectedRevision,
  );

  /// Creates a hosted board (`POST /api/v3/boards`) gated by P0 Client Integrity.
  Future<Map<String, dynamic>> createBoard({
    required String sessionToken,
    required String title,
    String description = '',
    List<String> tags = const [],
    int minPostTier = 1,
    required ClientIntegrityProof integrity,
  }) async {
    return _postJson('/api/v3/boards', {
      'title': title,
      'description': description,
      'tags': tags,
      'min_post_tier': minPostTier,
      'client_integrity': integrity.toJson(),
    }, sessionToken: sessionToken);
  }

  Future<Map<String, dynamic>> vote({
    required String sessionToken,
    required String boardId,
    required String pollId,
    required String optionId,
  }) => _postJson(
    '/api/v3/boards/${Uri.encodeComponent(boardId)}/polls/${Uri.encodeComponent(pollId)}/votes',
    {'option_id': optionId},
    sessionToken: sessionToken,
  );

  /// Fetches the public board moderator Audit Log (`GET /api/v1/boards/:id/audit-log`).
  Future<List<Map<String, dynamic>>> fetchBoardAuditLog({
    required String boardId,
    int limit = 50,
  }) async {
    final json = await _getJson(
      '/api/v1/boards/${Uri.encodeComponent(boardId)}/audit-log?limit=$limit',
    );
    final raw = json['actions'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((entry) => Map<String, dynamic>.from(entry))
        .toList();
  }

  V3SessionState _parseAuthSession(Map<String, dynamic> json) {
    final accountMap = Map<String, dynamic>.from(
      json['account'] as Map? ?? const {},
    );
    final sessionMap = Map<String, dynamic>.from(
      json['session'] as Map? ?? const {},
    );
    return V3SessionState(
      sessionId: sessionMap['session_id'] as String? ?? '',
      sessionToken: sessionMap['session_token'] as String? ?? '',
      account: V3AccountState.fromJson(accountMap),
      integrityPlatform:
          sessionMap['integrity_platform'] as String? ?? 'unknown',
      expiresAt: sessionMap['expires_at'] is String
          ? DateTime.tryParse(sessionMap['expires_at'] as String)
          : null,
    );
  }

  Future<Map<String, dynamic>> legacyClaim(
    String token,
    Map<String, dynamic>? body,
  ) => _boardRequest('/api/v3/legacy-claim', token, body, 'POST');

  Future<String> profileDid(String did) async {
    final result = await _getJson(
      '/api/v1/profiles/${Uri.encodeComponent(did)}',
    );
    final resolved = result['did'];
    return resolved is String && resolved.startsWith('did:') ? resolved : did;
  }

  Future<bool> privateAuthor(
    String token,
    String owner,
    String did,
    bool? subscribed,
  ) async {
    final data = await _postJson('/api/v3/private-authors', {
      'expected_author_did': owner,
      'author_did': did,
      if (subscribed != null) 'subscribed': subscribed,
    }, sessionToken: token).timeout(const Duration(seconds: 15));
    if (data['author_did'] != did ||
        data['subscribed'] is! bool ||
        subscribed != null && data['subscribed'] != subscribed) {
      throw const V3RelayException(
        statusCode: 502,
        error: 'invalid_subscription_receipt',
      );
    }
    return data['subscribed'] as bool;
  }

  Future<Set<String>> boardSubscriptions(String token) async {
    final data = await _getJson(
      '/api/v3/board-subscriptions',
      sessionToken: token,
    ).timeout(const Duration(seconds: 15));
    if (data['board_ids'] is! List ||
        !(data['board_ids'] as List).every((id) => id is String)) {
      throw const V3RelayException(
        statusCode: 502,
        error: 'invalid_subscription_receipt',
      );
    }
    return (data['board_ids'] as List).cast<String>().toSet();
  }

  Future<String> setBoardSubscription(
    String token,
    String boardId,
    bool subscribed,
  ) async {
    final data = await _postJson('/api/v3/board-subscriptions', {
      'board_id': boardId,
      'subscribed': subscribed,
    }, sessionToken: token).timeout(const Duration(seconds: 15));
    if (data['board_id'] is! String || data['subscribed'] != subscribed) {
      throw const V3RelayException(
        statusCode: 502,
        error: 'invalid_subscription_receipt',
      );
    }
    return data['board_id'] as String;
  }

  Future<List<Map<String, dynamic>>> discussionPilots() async {
    try {
      final data = await _boardRequest(
        '/api/v3/discussion-pilots',
        null,
        null,
        'GET',
      );
      return (data['boards'] as List)
          .whereType<Map<String, dynamic>>()
          .where((b) => b['id'] is String && b['board_id'] is String)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<Map<String, dynamic>> consensus(
    String path, {
    String? token,
    Map<String, dynamic>? body,
    String method = 'POST',
  }) async {
    if (!RegExp(r'^/api/v3/(boards/[a-zA-Z0-9_-]+/|public-)?deliberations(/|$)')
            .hasMatch(path) ||
        path.contains('..')) {
      throw ArgumentError('Invalid deliberation path');
    }
    return _boardRequest(path, token, body, method);
  }

  Future<Map<String, dynamic>> companions(
    String board,
    String post, {
    String? token,
    Map<String, dynamic>? body,
  }) {
    if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(board) ||
        post.isEmpty ||
        post.contains(RegExp(r'[/#?]')) ||
        post == '.' ||
        post == '..') {
      throw ArgumentError('Invalid event path');
    }
    return _boardRequest(
      '/api/v3/boards/$board/companions/${Uri.encodeComponent(post)}',
      token,
      body,
      body == null ? 'GET' : 'POST',
    );
  }

  Future<Map<String, dynamic>> taste(
    String board,
    String resource, {
    String? token,
    Map<String, dynamic>? body,
    String method = 'POST',
  }) {
    if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(board) ||
        !RegExp(
          r'^(candidates\?domain=(food|film)|(reviews|moderation)/[^/?#]+)$',
        ).hasMatch(resource) ||
        resource.contains('..')) {
      throw ArgumentError('Invalid review path');
    }
    return _boardRequest(
      '/api/v3/boards/$board/taste/$resource',
      token,
      body,
      method,
    );
  }

  Future<Map<String, dynamic>> _boardRequest(
    String path,
    String? token,
    Map<String, dynamic>? body,
    String method,
  ) async {
    final request = http.Request(
      body == null ? 'GET' : method,
      Uri.parse('$_normalizedBase$path'),
    )..followRedirects = false;
    request.headers.addAll(_headers(sessionToken: token));
    if (body != null) {
      request.headers['content-type'] = 'application/json';
      request.bodyBytes = utf8.encode(jsonEncode(body));
    }
    final response = await http.Response.fromStream(
      await _client.send(request).timeout(const Duration(seconds: 25)),
    );
    return _decodeOrThrow(response);
  }

  Future<Map<String, dynamic>> _getJson(
    String path, {
    String? sessionToken,
  }) async {
    final response = await _client.get(
      Uri.parse('$_normalizedBase$path'),
      headers: _headers(sessionToken: sessionToken),
    );
    return _decodeOrThrow(response);
  }

  Future<int> reportSafety({
    required String sessionToken,
    required Map<String, dynamic> report,
  }) async =>
      (await reportSafetyDetailed(
        sessionToken: sessionToken,
        report: report,
      )).id;

  Future<V3ReportReceipt> reportSafetyDetailed({
    required String sessionToken,
    required Map<String, dynamic> report,
  }) async {
    final reason = report['reason_code'];
    final type = report['entity_type'];
    if (type == 'profile' &&
        reason == V3ReportCategories.suspectedMisinformation) {
      throw const V3RelayException(
        statusCode: 422,
        error: 'invalid_reason_code',
      );
    }
    final response = await _client
        .post(
          Uri.parse('$_normalizedBase/api/v3/safety/reports'),
          headers: {
            'content-type': 'application/json',
            ..._headers(sessionToken: sessionToken),
          },
          body: jsonEncode(_validatedReport(report)),
        )
        .timeout(const Duration(seconds: 15));
    final result = _decodeOrThrow(response);
    final event = result['event'];
    final id = event is Map ? event['id'] : null;
    if (id is! int ||
        id <= 0 ||
        event['event_type'] != report['event_type'] ||
        event['target_ref'] !=
            "${report['entity_type']}:${report['entity_id']}") {
      throw const V3RelayException(
        statusCode: 502,
        error: 'invalid_safety_receipt',
      );
    }
    return V3ReportReceipt(
      id: id,
      duplicate: response.statusCode == 200,
      reasonCode: event['reason_code'] is String
          ? event['reason_code'] as String
          : null,
      reviewer: V3ReportReviewer.parse(result),
    );
  }

  Map<String, dynamic> _validatedReport(Map<String, dynamic> report) {
    try {
      return V3ReportCategories.validateQueued(report);
    } on V3ReportDetailsException catch (e) {
      throw V3RelayException(statusCode: 422, error: e.code);
    }
  }

  Future<String> communityAuthorization(
    String sessionToken,
    String commitment,
    ClientIntegrityProof proof,
  ) async {
    final json = await _postJson('/api/v3/auth/community-authorization', {
      'commitment': commitment,
      'client_integrity': proof.toJson(),
    }, sessionToken: sessionToken);
    return json['authorization'] as String;
  }

  Future<Map<String, dynamic>> _postJson(
    String path,
    Map<String, dynamic> body, {
    String? sessionToken,
  }) async {
    final response = await _client.post(
      Uri.parse('$_normalizedBase$path'),
      headers: {
        'content-type': 'application/json',
        ..._headers(sessionToken: sessionToken),
      },
      body: jsonEncode(body),
    );
    return _decodeOrThrow(response);
  }

  Map<String, String> _headers({String? sessionToken}) => {
    ...AnsibleProtocol.headers,
    if (sessionToken != null && sessionToken.isNotEmpty)
      'authorization': 'Bearer $sessionToken',
  };

  Map<String, dynamic> _decodeOrThrow(http.Response response) {
    final text = utf8.decode(response.bodyBytes);
    // Gateways may return HTML; retain a typed, reason-coded failure.
    dynamic parsed;
    try {
      parsed = text.trim().isEmpty ? <String, dynamic>{} : jsonDecode(text);
    } catch (_) {
      throw V3RelayException(
        statusCode: response.statusCode,
        error: 'invalid_server_response',
      );
    }
    final decoded = parsed;
    final map = decoded is Map
        ? Map<String, dynamic>.from(decoded)
        : <String, dynamic>{};

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final rawMissing = map['missing_attributes'];
      final missingAttrs = rawMissing is List
          ? rawMissing.map((e) => e.toString()).toList()
          : const <String>[];
      throw V3RelayException(
        statusCode: response.statusCode,
        error:
            map['error'] as String? ??
            map['code'] as String? ??
            'relay_request_failed',
        reasonCode: map['reason_code'] as String?,
        detail:
            map['detail'] as String? ??
            map['message'] as String? ??
            map['statement_id'] as String?,
        fallbackHint: map['fallback_hint'] as String?,
        retryAfter:
            map['retry_after_ms'] is num &&
                (map['retry_after_ms'] as num).isFinite &&
                (map['retry_after_ms'] as num) >= 0
            ? Duration(
                milliseconds: (map['retry_after_ms'] as num).ceil(),
              )
            : null,
        requiredTrustTier: (map['required_trust_tier'] as num?)?.toInt(),
        currentTrustTier: (map['current_trust_tier'] as num?)?.toInt(),
        missingAttributes: missingAttrs,
      );
    }

    return map;
  }
}
