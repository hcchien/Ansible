import 'dart:convert';
import 'dart:io';

import 'package:ansible_vc/ansible_vc.dart';
import 'package:http/http.dart' as http;

import '../config/app_environment.dart';
import 'mydata_derived_credential_request_service.dart';

/// HTTP client for the Tris-Aura Issuer Server (ansible_issuer).
///
/// Endpoints:
///   POST /api/v1/vc/request — request an email OTP
///   POST /api/v1/vc/issue   — verify OTP and receive a signed W3C VC

// ─── Model classes ────────────────────────────────────────────────────────────

class VcIssuanceChallenge {
  /// Human-readable status hint from the server.
  final String hint;

  /// OTP returned by the server in mock mode (null in production).
  final String? otp;

  const VcIssuanceChallenge({required this.hint, this.otp});

  factory VcIssuanceChallenge.fromJson(Map<String, dynamic> json) =>
      VcIssuanceChallenge(
        hint: json['hint'] as String? ?? '',
        otp: json['otp'] as String?,
      );

  /// True when the server is running in mock mode and returned the OTP directly.
  bool get isMockOtp => otp != null;
}

class TwProviderOffer {
  final String offerId;
  final String state;
  final Uri authorizationUrl;
  final DateTime expiresAt;

  const TwProviderOffer({
    required this.offerId,
    required this.state,
    required this.authorizationUrl,
    required this.expiresAt,
  });

  factory TwProviderOffer.fromJson(Map<String, dynamic> json) =>
      TwProviderOffer(
        offerId: json['offer_id'] as String,
        state: json['state'] as String,
        authorizationUrl: Uri.parse(json['authorization_url'] as String),
        expiresAt: DateTime.parse(json['expires_at'] as String),
      );
}

class TwProviderStatus {
  final String status;

  const TwProviderStatus({required this.status});

  bool get isVerified => status == 'verified';
}

class MobileMoicaRPOffer {
  final String offerId;
  final Uri deepLinkUrl;
  final DateTime expiresAt;

  const MobileMoicaRPOffer({
    required this.offerId,
    required this.deepLinkUrl,
    required this.expiresAt,
  });

  factory MobileMoicaRPOffer.fromJson(Map<String, dynamic> json) =>
      MobileMoicaRPOffer(
        offerId: json['offer_id'] as String,
        deepLinkUrl: Uri.parse(json['deep_link_url'] as String),
        expiresAt: DateTime.parse(json['expires_at'] as String),
      );
}

class MobileMoicaRPStatus {
  final String status;

  const MobileMoicaRPStatus({required this.status});

  bool get isVerified => status == 'verified';
}

class PassportIssuanceChallenge {
  final String challengeId;
  final String nonce;
  final Uri issuer;
  final String scope;
  final String circuitManifestVersion;
  final DateTime expiresAt;

  const PassportIssuanceChallenge({
    required this.challengeId,
    required this.nonce,
    required this.issuer,
    required this.scope,
    required this.circuitManifestVersion,
    required this.expiresAt,
  });

  factory PassportIssuanceChallenge.fromJson(Map<String, dynamic> json) =>
      PassportIssuanceChallenge(
        challengeId: json['challenge_id'] as String,
        nonce: json['nonce'] as String,
        issuer: Uri.parse(json['issuer'] as String),
        scope: json['scope'] as String,
        circuitManifestVersion: json['circuit_manifest_version'] as String,
        expiresAt: DateTime.parse(json['expires_at'] as String),
      );
}

class NaturalPersonCardIssuanceChallenge {
  final String challengeId;
  final String nonce;
  final String did;
  final Uri issuer;
  final String scope;
  final String circuitManifestVersion;
  final String verificationKeyHash;
  final String revocationRoot;
  final DateTime expiresAt;

  const NaturalPersonCardIssuanceChallenge({
    required this.challengeId,
    required this.nonce,
    required this.did,
    required this.issuer,
    required this.scope,
    required this.circuitManifestVersion,
    required this.verificationKeyHash,
    required this.revocationRoot,
    required this.expiresAt,
  });

  factory NaturalPersonCardIssuanceChallenge.fromJson(
    Map<String, dynamic> json,
  ) => NaturalPersonCardIssuanceChallenge(
    challengeId: json['challenge_id'] as String,
    nonce: json['nonce'] as String,
    did: json['did'] as String,
    issuer: Uri.parse(json['issuer'] as String),
    scope: json['scope'] as String,
    circuitManifestVersion: json['circuit_manifest_version'] as String,
    verificationKeyHash: json['verification_key_hash'] as String,
    revocationRoot: json['revocation_root'] as String,
    expiresAt: DateTime.parse(json['expires_at'] as String).toUtc(),
  );
}

class VcIssuerException implements Exception {
  final int statusCode;
  final String error;

  const VcIssuerException({required this.statusCode, required this.error});

  @override
  String toString() => 'VcIssuerException($statusCode $error)';
}

// ─── Client ──────────────────────────────────────────────────────────────────

class VcIssuerClient
    implements MyDataDerivedChallengeProvider, MyDataEvidenceProvider {
  final Uri _baseUri;
  final http.Client _client;
  final Duration timeout;

  VcIssuerClient({
    String? baseUrl,
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  }) : _baseUri = Uri.parse(baseUrl ?? AppEnvironment.issuerBaseUrl),
       _client = client ?? http.Client();

  @override
  Uri get expectedDerivedAudience => expectedIssuerOrigin;

  Uri get expectedIssuerOrigin => Uri(
    scheme: _baseUri.scheme,
    host: _baseUri.host,
    port: _baseUri.hasPort ? _baseUri.port : null,
  );

  /// POST /api/v1/vc/request
  ///
  /// Requests an OTP for [email] on behalf of [did].
  /// In mock mode the returned [VcIssuanceChallenge.otp] field is non-null and
  /// can be passed directly to [issueCredential].
  Future<VcIssuanceChallenge> requestEmailVerification({
    required String did,
    required String email,
  }) async {
    final body = await _postJson('/api/v1/vc/request', {
      'did': did,
      'email': email,
    });
    return VcIssuanceChallenge.fromJson(body);
  }

  /// POST /api/v1/vc/issue
  ///
  /// Verifies [otp] and returns the raw W3C VC JSON map.
  /// Callers should parse this with [VerifiableCredential.fromJson].
  Future<Map<String, dynamic>> issueCredential({
    required String did,
    required String email,
    required String otp,
  }) async {
    final body = await _postJson('/api/v1/vc/issue', {
      'did': did,
      'email': email,
      'otp': otp,
    });
    return body['vc'] as Map<String, dynamic>;
  }

  Future<TwProviderOffer> startTwProviderFlow({
    required String did,
    required String email,
  }) async {
    final body = await _postJson('/api/v1/vc/tw/start', {
      'did': did,
      'email': email,
    });
    return TwProviderOffer.fromJson(body);
  }

  Future<TwProviderStatus> getTwProviderStatus(String offerId) async {
    final body = await _getJson('/api/v1/vc/tw/status/$offerId');
    return TwProviderStatus(status: body['status'] as String? ?? 'unknown');
  }

  Future<Map<String, dynamic>> issueTwProviderCredential({
    required String did,
    required String email,
    required String offerId,
  }) async {
    final body = await _postJson('/api/v1/vc/tw/issue', {
      'did': did,
      'email': email,
      'offer_id': offerId,
    });
    return body['vc'] as Map<String, dynamic>;
  }

  Future<MobileMoicaRPOffer> startMobileMoicaRPFlow({
    required String holderDid,
    required String nationalId,
    required String consentVersion,
    required String consentCopyHash,
    required String locale,
  }) async {
    final body = await _postJson('/api/v1/vc/mobilemoica/start', {
      'holder_did': holderDid,
      'national_id': nationalId,
      'consent_version': consentVersion,
      'consent_copy_hash': consentCopyHash,
      'locale': locale,
    });
    return MobileMoicaRPOffer.fromJson(body);
  }

  Future<MobileMoicaRPStatus> getMobileMoicaRPStatus(String offerId) async {
    final body = await _getJson('/api/v1/vc/mobilemoica/status/$offerId');
    return MobileMoicaRPStatus(status: body['status'] as String? ?? 'unknown');
  }

  Future<Map<String, dynamic>> issueMobileMoicaRPCredential({
    required String holderDid,
    required String offerId,
  }) async {
    final body = await _postJson('/api/v1/vc/mobilemoica/issue', {
      'holder_did': holderDid,
      'offer_id': offerId,
    });
    return body['vc'] as Map<String, dynamic>;
  }

  Future<List<Map<String, dynamic>>> issuePassportCredential({
    required String did,
    required String challengeId,
    required String challengeNonce,
    required String nationality,
    required String zkpProof,
    required String zkpCircuitVersion,
    required String verificationKeyHash,
    required String holderSignature,
  }) async {
    final body = await _postJson('/api/v1/vc/passport/issue', {
      'did': did,
      'challenge_id': challengeId,
      'challenge_nonce': challengeNonce,
      'nationality': nationality,
      'zkp_proof': zkpProof,
      'zkp_circuit_version': zkpCircuitVersion,
      'verification_key_hash': verificationKeyHash,
      'holder_signature': holderSignature,
    });
    final credentials = body['credentials'] as List<dynamic>? ?? const [];
    return credentials
        .map((value) => Map<String, dynamic>.from(value as Map))
        .toList(growable: false);
  }

  Future<PassportIssuanceChallenge> requestPassportChallenge({
    required String did,
  }) async {
    final body = await _postJson('/api/v1/vc/passport/challenges', {
      'did': did,
    });
    return PassportIssuanceChallenge.fromJson(body);
  }

  Future<NaturalPersonCardIssuanceChallenge> requestNaturalPersonCardChallenge({
    required String did,
  }) async {
    final body = await _postJson('/api/v1/vc/natural-person-card/challenges', {
      'did': did,
    });
    return NaturalPersonCardIssuanceChallenge.fromJson(body);
  }

  Future<Map<String, dynamic>> issueNaturalPersonCardCredential({
    required String did,
    required String challengeId,
    required String challengeNonce,
    required Map<String, Object?> proofEnvelope,
    required String zkpCircuitVersion,
    required String verificationKeyHash,
    required String revocationRoot,
    required String holderSignature,
  }) async {
    final body = await _postJson('/api/v1/vc/natural-person-card/issue', {
      'did': did,
      'challenge_id': challengeId,
      'challenge_nonce': challengeNonce,
      'zkp_proof': proofEnvelope,
      'zkp_circuit_version': zkpCircuitVersion,
      'verification_key_hash': verificationKeyHash,
      'revocation_root': revocationRoot,
      'holder_signature': holderSignature,
    });
    return Map<String, dynamic>.from(body['vc'] as Map);
  }

  @override
  Future<MyDataDerivedChallenge> requestMyDataDerivedChallenge({
    required String holderDid,
    required String sourceKind,
    required String sourceDigest,
    required MinimalDerivedClaim requestedClaim,
    required String purpose,
    required String consentVersion,
  }) async {
    final body = await _postJson('/api/v1/vc/derived/challenges', {
      'holder_did': holderDid,
      'source_kind': sourceKind,
      'source_digest': sourceDigest,
      'requested_claim': requestedClaim.name,
      'purpose': purpose,
      'consent_version': consentVersion,
    });
    return MyDataDerivedChallenge.fromJson(body);
  }

  @override
  Future<MyDataEvidenceReceipt> submitMyDataEvidence({
    required MyDataEvidenceAuthorization authorization,
    required String holderSignature,
    required File original,
  }) async {
    final request =
        http.StreamedRequest('POST', _endpoint('/api/v1/vc/derived/evidence'))
          ..followRedirects = false
          ..headers.addAll({
            'content-type': 'application/vnd.elix.mydata-evidence+zip',
            'x-elix-challenge-id': authorization.challenge.challengeId,
            'x-elix-challenge-nonce': authorization.challenge.nonce,
            'x-elix-holder-did': authorization.holderDid,
            'x-elix-audience': authorization.challenge.audience.toString(),
            'x-elix-source-kind': authorization.challenge.sourceKind,
            'x-elix-source-digest': authorization.challenge.sourceDigest,
            'x-elix-requested-claim':
                authorization.challenge.requestedClaim.name,
            'x-elix-purpose': authorization.challenge.purpose,
            'x-elix-consent-version': authorization.challenge.consentVersion,
            'x-elix-holder-signature': holderSignature,
          })
          ..contentLength = await original.length();
    // Stream the original exactly once. It is never embedded in JSON or
    // buffered as a second in-memory copy by the app.
    final responseFuture = _client.send(request).timeout(timeout);
    try {
      await request.sink.addStream(original.openRead());
    } finally {
      await request.sink.close();
    }
    final streamedResponse = await responseFuture;
    final response = await http.Response.fromStream(
      streamedResponse,
    ).timeout(timeout);
    final decoded = _decodeObject(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw VcIssuerException(
        statusCode: response.statusCode,
        error: (decoded['error'] as String?) ?? 'unknown_error',
      );
    }
    return MyDataEvidenceReceipt.fromJson(decoded);
  }

  // ─── Helpers ──────────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> _postJson(
    String path,
    Map<String, Object?> body,
  ) async {
    final response = await _client
        .post(
          _endpoint(path),
          headers: const {'content-type': 'application/json'},
          body: jsonEncode(body),
        )
        .timeout(timeout);

    final decoded = _decodeObject(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw VcIssuerException(
        statusCode: response.statusCode,
        error: (decoded['error'] as String?) ?? 'unknown_error',
      );
    }
    return decoded;
  }

  Future<Map<String, dynamic>> _getJson(String path) async {
    final response = await _client
        .get(
          _endpoint(path),
          headers: const {'content-type': 'application/json'},
        )
        .timeout(timeout);

    final decoded = _decodeObject(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw VcIssuerException(
        statusCode: response.statusCode,
        error: (decoded['error'] as String?) ?? 'unknown_error',
      );
    }
    return decoded;
  }

  Map<String, dynamic> _decodeObject(String body) {
    final decoded = jsonDecode(body);
    if (decoded is Map<String, dynamic>) return decoded;
    throw const FormatException('Expected JSON object from Issuer server');
  }

  Uri _endpoint(String path) {
    final base = _baseUri.path.endsWith('/')
        ? _baseUri.path.substring(0, _baseUri.path.length - 1)
        : _baseUri.path;
    return _baseUri.replace(path: '$base$path');
  }

  void close() => _client.close();
}
