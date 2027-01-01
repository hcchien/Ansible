import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../config/protocol.dart';
import 'v3_draft_payload_codec.dart';

/// Typed exception for /api/v3/drafts, /api/v3/draft-keys, and /api/v3/draft-sync.
class V3DraftsException implements Exception {
  const V3DraftsException({
    required this.statusCode,
    required this.error,
    this.field,
    this.detail,
    this.retryAfter,
    this.serverDraft,
    this.etag,
    this.limit,
    this.limitBytes,
    this.publishedEntityType,
    this.publishedEntityId,
    this.publishedAt,
    this.deletedAt,
  });

  final int statusCode;
  final String error;
  final String? field;
  final String? detail;
  final Duration? retryAfter;
  final V3ServerDraft? serverDraft;
  final String? etag;
  final int? limit;
  final int? limitBytes;
  final String? publishedEntityType;
  final String? publishedEntityId;
  final DateTime? publishedAt;
  final DateTime? deletedAt;

  bool get isUnauthorized =>
      statusCode == 401 || error == 'invalid_hosted_session';
  bool get isMissingScope =>
      statusCode == 403 && error == 'missing_required_scope';
  bool get isInvalidOrigin => statusCode == 403 && error == 'invalid_origin';
  bool get isSyncNotEnabled =>
      statusCode == 403 && error == 'draft_sync_not_enabled';
  bool get isAccountChanged => statusCode == 409 && error == 'account_changed';
  bool get isRevisionConflict =>
      (statusCode == 409 && error == 'draft_revision_conflict') ||
      statusCode == 412;
  bool get isKeyGenerationConflict =>
      statusCode == 409 && error == 'draft_key_generation_conflict';
  bool get isKeyExists => statusCode == 409 && error == 'draft_key_exists';
  bool get isLimitReached =>
      statusCode == 409 && error == 'draft_limit_reached';
  bool get isPublished => statusCode == 410 && error == 'draft_published';
  bool get isDeleted => statusCode == 410 && error == 'draft_deleted';
  bool get isTooLarge => statusCode == 413 || error == 'draft_too_large';
  bool get isUpgradeRequired =>
      statusCode == 426 || error == 'upgrade_required';
  bool get isBaseRevisionRequired =>
      statusCode == 428 || error == 'draft_base_revision_required';
  bool get isRateLimited => statusCode == 429 || error == 'rate_limited';
  bool get isRetryableServerError => statusCode >= 500;

  @override
  String toString() =>
      'V3DraftsException($statusCode, $error${field != null ? '[$field]' : ''}${detail != null ? ': $detail' : ''})';
}

class V3ServerDraft {
  const V3ServerDraft({
    required this.id,
    required this.kind,
    required this.revision,
    required this.envelope,
    this.createdAt,
    this.updatedAt,
    this.expiresAt,
    this.etag,
  });

  final String id;
  final V3DraftKind kind;
  final int revision;
  final V3DraftEnvelope envelope;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? expiresAt;
  final String? etag;

  factory V3ServerDraft.fromJson(Map<String, dynamic> json, {String? etag}) =>
      V3ServerDraft(
        id: (json['id'] as String).toLowerCase(),
        kind: V3DraftKind.parse(json['kind'] as String? ?? 'post'),
        revision: (json['revision'] as num?)?.toInt() ?? 1,
        envelope: V3DraftEnvelope.fromJson(
          Map<String, dynamic>.from(json['envelope'] as Map),
        ),
        createdAt: json['created_at'] is String
            ? DateTime.tryParse(json['created_at'] as String)
            : null,
        updatedAt: json['updated_at'] is String
            ? DateTime.tryParse(json['updated_at'] as String)
            : null,
        expiresAt: json['expires_at'] is String
            ? DateTime.tryParse(json['expires_at'] as String)
            : null,
        etag: etag,
      );
}

class V3DraftListPage {
  const V3DraftListPage({required this.drafts, this.nextCursor});
  final List<V3ServerDraft> drafts;
  final String? nextCursor;
}

class V3DraftKeyEnvelope {
  const V3DraftKeyEnvelope({
    required this.envelopeId,
    required this.keyId,
    required this.generation,
    required this.method,
    required this.wrapAlg,
    required this.nonce,
    required this.wrappedKey,
    this.credentialId,
    this.kdf,
    this.kdfParams,
    this.salt,
    this.envelopeVersion = 1,
  });

  final String envelopeId;
  final String keyId;
  final int generation;
  final String method;
  final String wrapAlg;
  final String nonce;
  final String wrappedKey;
  final String? credentialId;
  final String? kdf;
  final Map<String, dynamic>? kdfParams;
  final String? salt;
  final int envelopeVersion;

  factory V3DraftKeyEnvelope.fromJson(Map<String, dynamic> json) =>
      V3DraftKeyEnvelope(
        envelopeId: json['envelope_id'] as String? ?? '',
        keyId: json['key_id'] as String? ?? '',
        generation: (json['generation'] as num?)?.toInt() ?? 0,
        method: json['method'] as String? ?? '',
        wrapAlg: json['wrap_alg'] as String? ?? 'A256GCM',
        nonce: json['nonce'] as String? ?? '',
        wrappedKey: json['wrapped_key'] as String? ?? '',
        credentialId: json['credential_id'] as String?,
        kdf: json['kdf'] as String?,
        kdfParams: json['kdf_params'] is Map
            ? Map<String, dynamic>.from(json['kdf_params'] as Map)
            : null,
        salt: json['salt'] as String?,
        envelopeVersion: (json['envelope_version'] as num?)?.toInt() ?? 1,
      );
}

class V3DraftKeyState {
  const V3DraftKeyState({
    required this.generation,
    this.keyId,
    this.envelopes = const [],
  });

  final int generation;
  final String? keyId;
  final List<V3DraftKeyEnvelope> envelopes;

  factory V3DraftKeyState.fromJson(Map<String, dynamic> json) {
    final raw = json['envelopes'];
    final envelopes = raw is List
        ? raw
              .whereType<Map>()
              .map(
                (e) =>
                    V3DraftKeyEnvelope.fromJson(Map<String, dynamic>.from(e)),
              )
              .toList()
        : const <V3DraftKeyEnvelope>[];
    return V3DraftKeyState(
      generation: (json['generation'] as num?)?.toInt() ?? 0,
      keyId: json['key_id'] as String?,
      envelopes: envelopes,
    );
  }
}

class V3DraftSyncSettings {
  const V3DraftSyncSettings({
    required this.enabled,
    this.consentedAt,
    this.consentVersion,
    this.isUnset = false,
  });

  final bool enabled;
  final DateTime? consentedAt;
  final String? consentVersion;

  /// True only when the account has never enabled or disabled sync.
  final bool isUnset;

  factory V3DraftSyncSettings.fromJson(Map<String, dynamic> json) {
    if (json['configured'] != null && json['configured'] is! bool) {
      throw const V3DraftsException(
        statusCode: 502,
        error: 'invalid_server_response',
      );
    }
    final bool unset;
    if (json['configured'] is bool) {
      unset = json['configured'] == false;
    } else if (json.containsKey('enabled') && json['enabled'] == null) {
      unset = true;
    } else if (json['enabled'] is bool) {
      unset =
          json['enabled'] == false &&
          json['consented_at'] == null &&
          json['consent_version'] == null &&
          json['updated_at'] == null;
    } else {
      throw const V3DraftsException(
        statusCode: 502,
        error: 'invalid_server_response',
      );
    }
    return V3DraftSyncSettings(
      isUnset: unset,
      enabled: json['enabled'] == true,
      consentedAt: json['consented_at'] is String
          ? DateTime.tryParse(json['consented_at'] as String)
          : null,
      consentVersion: json['consent_version'] as String?,
    );
  }
}

/// HTTP client for V3 E2EE Drafts, Draft Keys, and Draft Sync Consent APIs.
class V3DraftsClient {
  V3DraftsClient({
    required this.baseUrl,
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  }) : _client = client ?? http.Client();

  static const int maxRequestBytes = 262144; // 256 KiB

  final String baseUrl;
  final http.Client _client;
  final Duration timeout;

  String get _normalizedBase => baseUrl.replaceAll(RegExp(r'/+$'), '');

  void close() => _client.close();

  Future<V3DraftListPage> listDrafts({
    required String sessionToken,
    int? limit,
    String? cursor,
  }) async {
    final query = <String, String>{
      if (limit != null) 'limit': '$limit',
      if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
    };
    final uri = Uri.parse('$_normalizedBase/api/v3/drafts')
        .replace(queryParameters: query.isEmpty ? null : query);
    final response = await _client
        .get(uri, headers: _headers(sessionToken: sessionToken))
        .timeout(timeout);
    final map = _decodeOrThrow(response);
    final raw = map['drafts'];
    final drafts = raw is List
        ? raw
              .whereType<Map>()
              .map(
                (item) =>
                    V3ServerDraft.fromJson(Map<String, dynamic>.from(item)),
              )
              .toList()
        : const <V3ServerDraft>[];
    return V3DraftListPage(
      drafts: drafts,
      nextCursor: map['next_cursor'] as String?,
    );
  }

  Future<V3ServerDraft> getDraft({
    required String sessionToken,
    required String draftId,
  }) async {
    final uri = Uri.parse(
      '$_normalizedBase/api/v3/drafts/${Uri.encodeComponent(draftId.toLowerCase())}',
    );
    final response = await _client
        .get(uri, headers: _headers(sessionToken: sessionToken))
        .timeout(timeout);
    final map = _decodeOrThrow(response);
    final etag = _headerCaseInsensitive(response.headers, 'etag');
    final draftMap = Map<String, dynamic>.from(
      map['draft'] as Map? ?? const {},
    );
    return V3ServerDraft.fromJson(draftMap, etag: etag);
  }

  Future<V3ServerDraft> putDraft({
    required String sessionToken,
    required String draftId,
    required V3DraftKind kind,
    required V3DraftEnvelope envelope,
    required String expectedAuthorDid,
    required int baseRevision,
  }) async {
    final body = <String, dynamic>{
      'kind': kind.wire,
      'envelope': envelope.toJson(),
      'expected_author_did': expectedAuthorDid,
      if (baseRevision == 0) 'base_revision': 0,
    };
    final encoded = utf8.encode(jsonEncode(body));
    if (encoded.length > maxRequestBytes) {
      throw const V3DraftsException(
        statusCode: 413,
        error: 'draft_too_large',
        limitBytes: maxRequestBytes,
      );
    }
    final uri = Uri.parse(
      '$_normalizedBase/api/v3/drafts/${Uri.encodeComponent(draftId.toLowerCase())}',
    );
    final request = http.Request('PUT', uri)
      ..headers.addAll({
        'content-type': 'application/json',
        ..._headers(sessionToken: sessionToken),
        if (baseRevision >= 1) 'if-match': '"$baseRevision"',
      })
      ..bodyBytes = encoded;
    final response = await http.Response.fromStream(
      await _client.send(request).timeout(timeout),
    );
    final map = _decodeOrThrow(response);
    final etag = _headerCaseInsensitive(response.headers, 'etag');
    final draftMap = Map<String, dynamic>.from(
      map['draft'] as Map? ?? const {},
    );
    return V3ServerDraft.fromJson(draftMap, etag: etag);
  }

  /// Sends expected_author_did in JSON body (never URL query) + strong If-Match.
  Future<void> deleteDraft({
    required String sessionToken,
    required String draftId,
    required String expectedAuthorDid,
    int? ifMatchRevision,
  }) async {
    final uri = Uri.parse(
      '$_normalizedBase/api/v3/drafts/${Uri.encodeComponent(draftId.toLowerCase())}',
    );
    final request = http.Request('DELETE', uri)
      ..headers.addAll({
        'content-type': 'application/json',
        ..._headers(sessionToken: sessionToken),
        if (ifMatchRevision != null && ifMatchRevision >= 1)
          'if-match': '"$ifMatchRevision"',
      })
      ..bodyBytes = utf8.encode(
        jsonEncode({'expected_author_did': expectedAuthorDid}),
      );
    final response = await http.Response.fromStream(
      await _client.send(request).timeout(timeout),
    );
    _decodeOrThrow(response);
  }

  Future<V3DraftKeyState> getDraftKeys({required String sessionToken}) async {
    final uri = Uri.parse('$_normalizedBase/api/v3/draft-keys');
    final response = await _client
        .get(uri, headers: _headers(sessionToken: sessionToken))
        .timeout(timeout);
    return V3DraftKeyState.fromJson(_decodeOrThrow(response));
  }

  Future<V3DraftKeyState> putDraftKeyEnvelope({
    required String sessionToken,
    required String envelopeId,
    required Map<String, dynamic> body,
    bool createOnly = false,
    String? ifMatch,
  }) async {
    final uri = Uri.parse(
      '$_normalizedBase/api/v3/draft-keys/envelopes/${Uri.encodeComponent(envelopeId.toLowerCase())}',
    );
    final request = http.Request('PUT', uri)
      ..headers.addAll({
        'content-type': 'application/json',
        ..._headers(sessionToken: sessionToken),
        if (createOnly) 'if-none-match': '*',
        if (ifMatch != null && ifMatch.isNotEmpty) 'if-match': ifMatch,
      })
      ..bodyBytes = utf8.encode(jsonEncode(body));
    final response = await http.Response.fromStream(
      await _client.send(request).timeout(timeout),
    );
    return V3DraftKeyState.fromJson(_decodeOrThrow(response));
  }

  Future<void> deleteDraftKeyEnvelope({
    required String sessionToken,
    required String envelopeId,
    required String expectedAuthorDid,
  }) async {
    final uri = Uri.parse(
      '$_normalizedBase/api/v3/draft-keys/envelopes/${Uri.encodeComponent(envelopeId.toLowerCase())}',
    );
    final request = http.Request('DELETE', uri)
      ..headers.addAll({
        'content-type': 'application/json',
        ..._headers(sessionToken: sessionToken),
      })
      ..bodyBytes = utf8.encode(
        jsonEncode({'expected_author_did': expectedAuthorDid}),
      );
    final response = await http.Response.fromStream(
      await _client.send(request).timeout(timeout),
    );
    _decodeOrThrow(response);
  }

  Future<V3DraftKeyState> resetDraftKeys({
    required String sessionToken,
    required String expectedAuthorDid,
    required int expectedGeneration,
    required String newKeyId,
    required List<Map<String, dynamic>> envelopes,
  }) async {
    final uri = Uri.parse('$_normalizedBase/api/v3/draft-keys/reset');
    final response = await _client
        .post(
          uri,
          headers: {
            'content-type': 'application/json',
            ..._headers(sessionToken: sessionToken),
          },
          body: jsonEncode({
            'expected_author_did': expectedAuthorDid,
            'expected_generation': expectedGeneration,
            'key_id': newKeyId,
            'envelopes': envelopes,
          }),
        )
        .timeout(timeout);
    return V3DraftKeyState.fromJson(_decodeOrThrow(response));
  }

  Future<V3DraftSyncSettings> getDraftSync({
    required String sessionToken,
  }) async {
    final uri = Uri.parse('$_normalizedBase/api/v3/draft-sync');
    final response = await _client
        .get(uri, headers: _headers(sessionToken: sessionToken))
        .timeout(timeout);
    return V3DraftSyncSettings.fromJson(_decodeOrThrow(response));
  }

  Future<V3DraftSyncSettings> putDraftSync({
    required String sessionToken,
    required bool enabled,
    required String expectedAuthorDid,
    String consentVersion = 'v1',
    bool deleteEnvelopes = false,
    bool onlyIfUnset = false,
  }) async {
    final uri = Uri.parse('$_normalizedBase/api/v3/draft-sync');
    final request = http.Request('PUT', uri)
      ..headers.addAll({
        'content-type': 'application/json',
        ..._headers(sessionToken: sessionToken),
      })
      ..bodyBytes = utf8.encode(
        jsonEncode({
          'enabled': enabled,
          'consent_version': consentVersion,
          'expected_author_did': expectedAuthorDid,
          if (!enabled && deleteEnvelopes) 'delete_envelopes': true,
          if (onlyIfUnset) 'only_if_unset': true,
        }),
      );
    final response = await http.Response.fromStream(
      await _client.send(request).timeout(timeout),
    );
    return V3DraftSyncSettings.fromJson(_decodeOrThrow(response));
  }

  Map<String, String> _headers({required String sessionToken}) => {
    ...AnsibleProtocol.headers,
    'authorization': 'Bearer $sessionToken',
  };

  static String? _headerCaseInsensitive(
    Map<String, String> headers,
    String name,
  ) {
    final lower = name.toLowerCase();
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == lower) return entry.value;
    }
    return null;
  }

  static Duration? parseRetryAfter(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final seconds = int.tryParse(trimmed);
    if (seconds != null && seconds >= 0) {
      return Duration(seconds: seconds);
    }
    try {
      final date = HttpDate.parse(trimmed);
      final diff = date.difference(DateTime.now().toUtc());
      return diff.isNegative ? Duration.zero : diff;
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> _decodeOrThrow(http.Response response) {
    final text = utf8.decode(response.bodyBytes);
    dynamic parsed;
    try {
      parsed = text.trim().isEmpty ? <String, dynamic>{} : jsonDecode(text);
    } catch (_) {
      throw V3DraftsException(
        statusCode: response.statusCode,
        error: 'invalid_server_response',
      );
    }
    final map = parsed is Map
        ? Map<String, dynamic>.from(parsed)
        : <String, dynamic>{};

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final etag = _headerCaseInsensitive(response.headers, 'etag');
      V3ServerDraft? serverDraft;
      if (map['draft'] is Map) {
        try {
          serverDraft = V3ServerDraft.fromJson(
            Map<String, dynamic>.from(map['draft'] as Map),
            etag: etag,
          );
        } catch (_) {}
      }
      throw V3DraftsException(
        statusCode: response.statusCode,
        error:
            map['error'] as String? ??
            map['code'] as String? ??
            'draft_request_failed',
        field: map['field'] as String?,
        detail: map['detail'] as String? ?? map['message'] as String?,
        retryAfter: parseRetryAfter(
          _headerCaseInsensitive(response.headers, 'retry-after'),
        ),
        serverDraft: serverDraft,
        etag: etag,
        limit: (map['limit'] as num?)?.toInt(),
        limitBytes: (map['limit_bytes'] as num?)?.toInt(),
        publishedEntityType: map['published_entity_type'] as String?,
        publishedEntityId: map['published_entity_id'] as String?,
        publishedAt: map['published_at'] is String
            ? DateTime.tryParse(map['published_at'] as String)
            : null,
        deletedAt: map['deleted_at'] is String
            ? DateTime.tryParse(map['deleted_at'] as String)
            : null,
      );
    }
    return map;
  }
}
