import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/protocol.dart';
import 'client_integrity_service.dart';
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
  });

  final int statusCode;
  final String error;
  final String? reasonCode;
  final String? detail;
  final String? fallbackHint;
  final int? requiredTrustTier;
  final int? currentTrustTier;

  bool get isPostingTierBlocked => error == 'posting_requires_tier';
  bool get isIntegrityFailure => error == 'client_integrity_failed';
  bool get isUnauthorized => statusCode == 401;

  @override
  String toString() =>
      'V3RelayException($statusCode, $error${reasonCode != null ? '/$reasonCode' : ''}${detail != null ? ': $detail' : ''})';
}

class V3OpReceipt {
  const V3OpReceipt({
    required this.accepted,
    required this.opId,
    required this.logId,
    required this.authorDid,
    required this.entityType,
    required this.entityId,
    required this.custodyClass,
  });

  final bool accepted;
  final String opId;
  final int logId;
  final String authorDid;
  final String entityType;
  final String entityId;
  final String custodyClass;

  factory V3OpReceipt.fromJson(Map<String, dynamic> json) {
    return V3OpReceipt(
      accepted: json['accepted'] as bool? ?? false,
      opId: json['op_id'] as String? ?? '',
      logId: (json['log_id'] as num?)?.toInt() ?? 0,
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
    final json = await _postJson(
      '/api/v1/integrity/challenges',
      {'platform': platform, 'action': action},
    );
    return ClientIntegrityChallenge.fromJson(json);
  }

  Future<V3SessionState> register({
    required String handle,
    required String authMethod,
    required String authSubject,
    required String clientType,
    required ClientIntegrityProof integrity,
  }) async {
    final json = await _postJson('/api/v3/auth/register', {
      'handle': handle,
      'auth_method': authMethod,
      'auth_subject': authSubject,
      'client_type': clientType,
      'client_integrity': integrity.toJson(),
    });
    return _parseAuthSession(json);
  }

  Future<V3SessionState> login({
    required String authMethod,
    required String authSubject,
    required String clientType,
    required ClientIntegrityProof integrity,
  }) async {
    final json = await _postJson('/api/v3/auth/login', {
      'auth_method': authMethod,
      'auth_subject': authSubject,
      'client_type': clientType,
      'client_integrity': integrity.toJson(),
    });
    return _parseAuthSession(json);
  }

  Future<V3AccountState> me({required String sessionToken}) async {
    final json = await _getJson(
      '/api/v3/auth/me',
      sessionToken: sessionToken,
    );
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

  /// Submits a plain JSON operation to Relay (`POST /api/v3/ops`).
  /// Relay validates the session, enforces board `min_post_tier`, and signs
  /// the canonical `did:elix` op on the server.
  Future<V3OpReceipt> submitOp({
    required String sessionToken,
    required String entityType,
    required String opType,
    required Map<String, dynamic> payload,
    String? entityId,
    String? opId,
  }) async {
    // Constitution V2.0 Base Rule 2: fail closed on private content.
    if (payload['visibility'] == 'private') {
      throw const V3RelayException(
        statusCode: 422,
        error: 'private_content_not_relayable',
        detail: 'Private content cannot be sent through the public V3 Relay op API.',
      );
    }

    final json = await _postJson(
      '/api/v3/ops',
      {
        if (opId != null && opId.isNotEmpty) 'op_id': opId,
        'entity_type': entityType,
        if (entityId != null && entityId.isNotEmpty) 'entity_id': entityId,
        'op_type': opType,
        'payload': payload,
      },
      sessionToken: sessionToken,
    );
    return V3OpReceipt.fromJson(json);
  }

  /// Creates a hosted board (`POST /api/v3/boards`) gated by P0 Client Integrity.
  Future<Map<String, dynamic>> createBoard({
    required String sessionToken,
    required String title,
    String description = '',
    List<String> tags = const [],
    int minPostTier = 1,
    required ClientIntegrityProof integrity,
  }) async {
    return _postJson(
      '/api/v3/boards',
      {
        'title': title,
        'description': description,
        'tags': tags,
        'min_post_tier': minPostTier,
        'client_integrity': integrity.toJson(),
      },
      sessionToken: sessionToken,
    );
  }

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
    final decoded = text.trim().isEmpty ? <String, dynamic>{} : jsonDecode(text);
    final map = decoded is Map
        ? Map<String, dynamic>.from(decoded)
        : <String, dynamic>{};

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw V3RelayException(
        statusCode: response.statusCode,
        error: map['error'] as String? ?? 'relay_request_failed',
        reasonCode: map['reason_code'] as String?,
        detail: map['detail'] as String? ?? map['message'] as String?,
        fallbackHint: map['fallback_hint'] as String?,
        requiredTrustTier: (map['required_trust_tier'] as num?)?.toInt(),
        currentTrustTier: (map['current_trust_tier'] as num?)?.toInt(),
      );
    }

    return map;
  }
}
