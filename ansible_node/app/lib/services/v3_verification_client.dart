import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/protocol.dart';
import 'client_integrity_service.dart';
import 'v3_relay_client.dart';
import 'v3_session_store.dart';

class V3PassportChallenge {
  const V3PassportChallenge({
    required this.challengeId,
    required this.nonce,
    required this.issuer,
    required this.scope,
    required this.circuitVersion,
    required this.expiresAt,
  });

  final String challengeId;
  final String nonce;
  final String issuer;
  final String scope;
  final String circuitVersion;
  final DateTime expiresAt;

  factory V3PassportChallenge.fromJson(Map<String, dynamic> json) {
    return V3PassportChallenge(
      challengeId: json['challenge_id'] as String? ?? '',
      nonce: json['nonce'] as String? ?? '',
      issuer: json['issuer'] as String? ?? 'https://issuer.elix.cool',
      scope: json['scope'] as String? ?? 'elix-passport-personhood-v1',
      circuitVersion: json['circuit_version'] as String? ?? '0.20.0',
      expiresAt:
          DateTime.tryParse(json['expires_at'] as String? ?? '') ??
          DateTime.now().toUtc().add(const Duration(minutes: 15)),
    );
  }
}

class V3OAuthStartResult {
  const V3OAuthStartResult({
    required this.provider,
    required this.state,
    required this.authorizeUrl,
    this.expiresAt,
  });

  final String provider;
  final String state;
  final String authorizeUrl;
  final DateTime? expiresAt;

  factory V3OAuthStartResult.fromJson(Map<String, dynamic> json) {
    return V3OAuthStartResult(
      provider: json['provider'] as String? ?? '',
      state: json['state'] as String? ?? '',
      authorizeUrl: json['authorize_url'] as String? ?? '',
      expiresAt: json['expires_at'] is String
          ? DateTime.tryParse(json['expires_at'] as String)
          : null,
    );
  }
}

class V3SmsStartResult {
  const V3SmsStartResult({
    required this.challengeId,
    required this.expiresAt,
    this.debugCode,
  });

  final String challengeId;
  final DateTime? expiresAt;
  final String? debugCode;

  factory V3SmsStartResult.fromJson(Map<String, dynamic> json) {
    return V3SmsStartResult(
      challengeId: json['challenge_id'] as String? ?? '',
      expiresAt: json['expires_at'] is String
          ? DateTime.tryParse(json['expires_at'] as String)
          : null,
      debugCode: json['debug_code'] as String?,
    );
  }
}

class V3VerificationResult {
  const V3VerificationResult({
    required this.verified,
    required this.source,
    required this.account,
    this.verifiedAttributes = const [],
    this.silentCredentials = const [],
    this.transferred = false,
    this.downgradedAccountId,
    this.publishedDraftOpId,
  });

  final bool verified;
  final String source;
  final V3AccountState account;
  final List<String> verifiedAttributes;
  final List<Map<String, dynamic>> silentCredentials;
  final bool transferred;
  final String? downgradedAccountId;
  final String? publishedDraftOpId;

  factory V3VerificationResult.fromJson(Map<String, dynamic> json) {
    final published = json['published_draft'] as Map?;
    final rawAttrs = json['verified_attributes'];
    final attrs = rawAttrs is List
        ? rawAttrs.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : const <String>[];
    final rawSilent = json['silent_credentials'];
    final silentCreds = rawSilent is List
        ? rawSilent
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
        : const <Map<String, dynamic>>[];
    return V3VerificationResult(
      verified: json['verified'] as bool? ?? false,
      source: json['source'] as String? ?? '',
      account: V3AccountState.fromJson(
        Map<String, dynamic>.from(json['account'] as Map? ?? const {}),
      ),
      verifiedAttributes: attrs,
      silentCredentials: silentCreds,
      transferred: json['transferred'] as bool? ?? false,
      downgradedAccountId: json['downgraded_account_id'] as String?,
      publishedDraftOpId:
          (published?['publication_id'] ?? published?['op_id']) as String?,
    );
  }
}

class V3DraftHandoff {
  const V3DraftHandoff({
    required this.handoffId,
    required this.status,
    required this.requiredTier,
    this.boardId,
    this.qrPayload,
    this.publishedOpId,
    this.expiresAt,
    this.disclosure,
  });

  final String handoffId;
  final String status;
  final int requiredTier;
  final String? boardId;
  final String? qrPayload;
  final String? publishedOpId;
  final DateTime? expiresAt;
  final String? disclosure;

  factory V3DraftHandoff.fromJson(Map<String, dynamic> json) {
    return V3DraftHandoff(
      handoffId: json['handoff_id'] as String? ?? '',
      status: json['status'] as String? ?? '',
      requiredTier: (json['required_tier'] as num?)?.toInt() ?? 2,
      boardId: json['board_id'] as String?,
      qrPayload: json['qr_payload'] as String?,
      publishedOpId:
          (json['published_publication_id'] ?? json['published_op_id'])
              as String?,
      expiresAt: json['expires_at'] is String
          ? DateTime.tryParse(json['expires_at'] as String)
          : null,
      disclosure: json['disclosure'] as String?,
    );
  }
}

/// V3 Phase 2 Thin-Client Verification & Cross-Device Draft Handoff client.
///
/// De-walletized: triggers on-demand Lv.1 SMS OTP and Lv.2 Passport NFC
/// verification directly against Elix Core API and receives updated
/// `trust_tier` (0 / 1 / 2). Only passport verification also returns minimal VCs;
/// ordinary authentication/publication never presents them.
class V3VerificationClient {
  V3VerificationClient({required this.baseUrl, http.Client? client})
    : _client = client ?? http.Client();

  final String baseUrl;
  final http.Client _client;

  String get _normalizedBase => baseUrl.replaceAll(RegExp(r'/+$'), '');

  void close() => _client.close();

  Future<V3OAuthStartResult> startOAuthVerification({
    required String sessionToken,
    required String provider,
    required String redirectUri,
    required ClientIntegrityProof integrity,
  }) async {
    final json = await _postJson('/api/v3/verify/oauth/start', {
      'provider': provider,
      'redirect_uri': redirectUri,
      'client_integrity': integrity.toJson(),
    }, sessionToken: sessionToken);
    return V3OAuthStartResult.fromJson(json);
  }

  Future<V3VerificationResult> completeOAuthVerification({
    required String sessionToken,
    required String provider,
    required String code,
    required String state,
    String? redirectUri,
    bool allowTransfer = false,
    String? handoffId,
  }) async {
    final json = await _postJson('/api/v3/verify/oauth/complete', {
      'provider': provider,
      'code': code,
      'state': state,
      if (redirectUri != null && redirectUri.isNotEmpty)
        'redirect_uri': redirectUri,
      'allow_transfer': allowTransfer,
      if (handoffId != null && handoffId.isNotEmpty) 'handoff_id': handoffId,
    }, sessionToken: sessionToken);
    return V3VerificationResult.fromJson(json);
  }

  Future<V3SmsStartResult> startSmsVerification({
    required String sessionToken,
    required String phone,
    required ClientIntegrityProof integrity,
  }) async {
    final json = await _postJson('/api/v3/verify/sms/start', {
      'phone': phone,
      'client_integrity': integrity.toJson(),
    }, sessionToken: sessionToken);
    return V3SmsStartResult.fromJson(json);
  }

  Future<V3VerificationResult> completeSmsVerification({
    required String sessionToken,
    required String challengeId,
    required String code,
    bool allowTransfer = false,
    String? handoffId,
  }) async {
    final json = await _postJson('/api/v3/verify/sms/complete', {
      'challenge_id': challengeId,
      'code': code,
      'allow_transfer': allowTransfer,
      if (handoffId != null && handoffId.isNotEmpty) 'handoff_id': handoffId,
    }, sessionToken: sessionToken);
    return V3VerificationResult.fromJson(json);
  }

  Future<V3PassportChallenge> requestPassportChallenge({
    required String sessionToken,
  }) async {
    final json = await _postJson(
      '/api/v3/verify/passport/challenge',
      const {},
      sessionToken: sessionToken,
    );
    return V3PassportChallenge.fromJson(json);
  }

  Future<V3VerificationResult> completePassportVerification({
    required String sessionToken,
    required Map<String, dynamic> proofEnvelope,
    required ClientIntegrityProof integrity,
    bool allowTransfer = false,
    String? handoffId,
  }) async {
    final json = await _postJson('/api/v3/verify/passport/complete', {
      'proof_envelope': proofEnvelope,
      'allow_transfer': allowTransfer,
      'client_integrity': integrity.toJson(),
      if (handoffId != null && handoffId.isNotEmpty) 'handoff_id': handoffId,
    }, sessionToken: sessionToken);
    return V3VerificationResult.fromJson(json);
  }

  Future<V3DraftHandoff> createDraftHandoff({
    required String sessionToken,
    required String boardId,
    required String entityType,
    required int requiredTier,
    required Map<String, dynamic> payload,
    required bool stagingDisclosed,
    int ttlSeconds = 900,
  }) async {
    if (!stagingDisclosed) {
      throw const V3RelayException(
        statusCode: 422,
        error: 'staging_disclosure_required',
        detail: 'Explicit user consent is required before temporarily staging a draft.',
      );
    }
    if (payload['visibility'] == 'private') {
      throw const V3RelayException(
        statusCode: 422,
        error: 'private_content_not_relayable',
      );
    }

    final json = await _postJson('/api/v3/drafts/handoff', {
      'staging_disclosed': true,
      'board_id': boardId,
      'entity_type': entityType,
      'required_tier': requiredTier,
      'ttl_seconds': ttlSeconds,
      'payload': payload,
    }, sessionToken: sessionToken);
    return V3DraftHandoff.fromJson(json);
  }

  Future<V3DraftHandoff> pollDraftHandoff({
    required String sessionToken,
    required String handoffId,
  }) async {
    final response = await _client.get(
      Uri.parse(
        '$_normalizedBase/api/v3/drafts/handoff/${Uri.encodeComponent(handoffId)}',
      ),
      headers: _headers(sessionToken),
    );
    return V3DraftHandoff.fromJson(_decodeOrThrow(response));
  }

  Future<Map<String, dynamic>> _postJson(
    String path,
    Map<String, dynamic> body, {
    required String sessionToken,
  }) async {
    final response = await _client.post(
      Uri.parse('$_normalizedBase$path'),
      headers: {'content-type': 'application/json', ..._headers(sessionToken)},
      body: jsonEncode(body),
    );
    return _decodeOrThrow(response);
  }

  Map<String, String> _headers(String sessionToken) => {
    ...AnsibleProtocol.headers,
    'authorization': 'Bearer $sessionToken',
  };

  Map<String, dynamic> _decodeOrThrow(http.Response response) {
    final text = utf8.decode(response.bodyBytes);
    dynamic decoded;
    try {
      decoded = text.trim().isEmpty ? <String, dynamic>{} : jsonDecode(text);
    } catch (_) {
      throw V3RelayException(
        statusCode: response.statusCode,
        error: 'invalid_server_response',
      );
    }
    final map = decoded is Map
        ? Map<String, dynamic>.from(decoded)
        : <String, dynamic>{};

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw V3RelayException(
        statusCode: response.statusCode,
        error: map['error'] as String? ?? 'verification_failed',
        reasonCode: map['reason_code'] as String?,
        detail: map['detail'] as String?,
        fallbackHint: map['fallback_hint'] as String?,
      );
    }
    return map;
  }
}
