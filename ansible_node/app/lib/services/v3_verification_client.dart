import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/protocol.dart';
import 'client_integrity_service.dart';
import 'v3_relay_client.dart';
import 'v3_session_store.dart';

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
    this.transferred = false,
    this.downgradedAccountId,
  });

  final bool verified;
  final String source;
  final V3AccountState account;
  final List<String> verifiedAttributes;
  final bool transferred;
  final String? downgradedAccountId;

  factory V3VerificationResult.fromJson(Map<String, dynamic> json) {
    final rawAttrs = json['verified_attributes'];
    final attrs = rawAttrs is List
        ? rawAttrs.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : const <String>[];
    return V3VerificationResult(
      verified: json['verified'] as bool? ?? false,
      source: json['source'] as String? ?? '',
      account: V3AccountState.fromJson(
        Map<String, dynamic>.from(json['account'] as Map? ?? const {}),
      ),
      verifiedAttributes: attrs,
      transferred: json['transferred'] as bool? ?? false,
      downgradedAccountId: json['downgraded_account_id'] as String?,
    );
  }
}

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
  }) async {
    final json = await _postJson('/api/v3/verify/oauth/complete', {
      'provider': provider,
      'code': code,
      'state': state,
      if (redirectUri != null && redirectUri.isNotEmpty)
        'redirect_uri': redirectUri,
      'allow_transfer': allowTransfer,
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
  }) async {
    final json = await _postJson('/api/v3/verify/sms/complete', {
      'challenge_id': challengeId,
      'code': code,
      'allow_transfer': allowTransfer,
    }, sessionToken: sessionToken);
    return V3VerificationResult.fromJson(json);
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
