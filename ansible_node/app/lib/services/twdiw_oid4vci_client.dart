// Portions of this implementation are derived from bonds-tw/backupTW-iOS
// (Apache License 2.0), OID4VCICollection.swift, upstream commit
// 413c827487624bcb5b0bdb93b1560910c2713f75. Modified for Dart and Elix.

import 'dart:convert';

import 'package:ansible_did/ansible_did.dart';
import 'package:ansible_store/ansible_store.dart';
import 'package:ansible_vc/ansible_vc.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import 'credential_payload_codec.dart';
import 'p256_jose.dart';
import 'wallet_holder_key_service.dart';

class TwdiwOid4vciException implements Exception {
  const TwdiwOid4vciException(this.code, this.message, {this.statusCode});

  final String code;
  final String message;
  final int? statusCode;

  @override
  String toString() => 'TwdiwOid4vciException($code): $message';
}

sealed class TwdiwCredentialOfferLink {
  const TwdiwCredentialOfferLink();

  factory TwdiwCredentialOfferLink.parse(String raw) {
    final value = raw.trim();
    final uri = Uri.tryParse(value);
    if (uri == null ||
        (uri.scheme != 'openid-credential-offer' &&
            uri.scheme != 'modadigitalwallet')) {
      throw const TwdiwOid4vciException(
        'invalid_offer_link',
        'This is not a supported credential-offer link.',
      );
    }
    final reference = uri.queryParameters['credential_offer_uri'];
    final inline = uri.queryParameters['credential_offer'];
    if ((reference == null) == (inline == null)) {
      throw const TwdiwOid4vciException(
        'invalid_offer_link',
        'Credential offer must be provided by value or by reference.',
      );
    }
    if (reference != null) {
      final referenceUri = Uri.tryParse(reference);
      if (!_safeHttps(referenceUri)) {
        throw const TwdiwOid4vciException(
          'invalid_offer_link',
          'Credential-offer reference must use HTTPS.',
        );
      }
      return TwdiwCredentialOfferReference(referenceUri!);
    }
    return TwdiwCredentialOfferInline(inline!);
  }
}

final class TwdiwCredentialOfferReference extends TwdiwCredentialOfferLink {
  const TwdiwCredentialOfferReference(this.uri);
  final Uri uri;
}

final class TwdiwCredentialOfferInline extends TwdiwCredentialOfferLink {
  const TwdiwCredentialOfferInline(this.json);
  final String json;
}

class TwdiwCredentialOffer {
  const TwdiwCredentialOffer({
    required this.credentialIssuer,
    required this.configurationIds,
    required this.preAuthorizedCode,
    required this.requiresTransactionCode,
  });

  final Uri credentialIssuer;
  final List<String> configurationIds;
  final String preAuthorizedCode;
  final bool requiresTransactionCode;

  factory TwdiwCredentialOffer.parse(Map<Object?, Object?> json) {
    final issuer = Uri.tryParse(json['credential_issuer']?.toString() ?? '');
    final rawIds = json['credential_configuration_ids'];
    final grants = json['grants'];
    final preAuthorized = grants is Map
        ? grants['urn:ietf:params:oauth:grant-type:pre-authorized_code']
        : null;
    final code = preAuthorized is Map
        ? preAuthorized['pre-authorized_code'] ??
              preAuthorized['pre_authorized_code']
        : null;
    final txCode = preAuthorized is Map ? preAuthorized['tx_code'] : null;
    if (!_safeHttps(issuer) ||
        rawIds is! List ||
        rawIds.isEmpty ||
        rawIds.any((item) => item is! String || item.trim().isEmpty) ||
        code is! String ||
        code.isEmpty) {
      throw const TwdiwOid4vciException(
        'invalid_offer',
        'Credential offer is malformed.',
      );
    }
    return TwdiwCredentialOffer(
      credentialIssuer: issuer!,
      configurationIds: List.unmodifiable(rawIds.cast<String>()),
      preAuthorizedCode: code,
      requiresTransactionCode: txCode != null,
    );
  }
}

/// A trust decision made from the official issuer directory and, for
/// production entries, its current registry evidence.
class TwdiwIssuerAuthorization {
  const TwdiwIssuerAuthorization({
    required this.organizationId,
    required this.issuerDid,
    required this.canonicalOrigin,
    required this.registryVerified,
    this.matchingOrganizationIds = const <String>{},
    this.trustedIssuerDids = const <String>{},
    this.allowedOrigins = const <String>{},
  });

  final String organizationId;
  final String issuerDid;
  final Uri canonicalOrigin;
  final bool registryVerified;
  final Set<String> matchingOrganizationIds;
  final Set<String> trustedIssuerDids;

  /// Exact HTTPS origins carried by the verified directory rows. Status and
  /// other secondary documents may only be read from this set.
  final Set<String> allowedOrigins;

  Set<String> get allOrganizationIds => {
    organizationId,
    ...matchingOrganizationIds,
  };

  Set<String> get allIssuerDids => {issuerDid, ...trustedIssuerDids};
}

/// Must refuse before the client contacts or signs for an untrusted URL.
abstract interface class TwdiwIssuerAuthorizer {
  Future<TwdiwIssuerAuthorization> authorize(Uri candidate);
}

abstract interface class TwdiwCredentialStatusChecker {
  Future<WalletCredentialStatus> check({
    required TwdiwCredential credential,
    required TwdiwIssuerAuthorization authorization,
  });
}

class TwdiwUncheckedStatusChecker implements TwdiwCredentialStatusChecker {
  const TwdiwUncheckedStatusChecker();

  @override
  Future<WalletCredentialStatus> check({
    required TwdiwCredential credential,
    required TwdiwIssuerAuthorization authorization,
  }) async => WalletCredentialStatus.unchecked;
}

typedef TwdiwHolderKeyFactory =
    DisposableHolderBindingKey Function(String collectionId);
typedef TwdiwIssuerAuthorizerFactory = TwdiwIssuerAuthorizer Function();

class TwdiwCollectionReceipt {
  const TwdiwCollectionReceipt({
    required this.credential,
    required this.acceptedClientId,
    required this.status,
  });

  final WalletCredential credential;
  final String acceptedClientId;
  final WalletCredentialStatus status;
}

class TwdiwOid4vciClient {
  TwdiwOid4vciClient({
    required WalletRepository walletRepository,
    required TwdiwIssuerAuthorizer authorizer,
    TwdiwIssuerAuthorizerFactory? authorizerFactory,
    http.Client? httpClient,
    TwdiwCredentialStatusChecker statusChecker =
        const TwdiwUncheckedStatusChecker(),
    SecureCredentialPayloadCodec payloadCodec =
        const SecureCredentialPayloadCodec(),
    TwdiwHolderKeyFactory? holderKeyFactory,
    P256CredentialSignatureVerifier? signatureVerifier,
    String Function()? collectionIdFactory,
    DateTime Function()? now,
  }) : _walletRepository = walletRepository,
       _authorizer = authorizer,
       _authorizerFactory = authorizerFactory,
       _http = httpClient ?? http.Client(),
       _statusChecker = statusChecker,
       _payloadCodec = payloadCodec,
       _holderKeyFactory =
           holderKeyFactory ??
           ((id) => GovernmentCredentialHolderKeyService(collectionId: id)),
       _credentialReader = TwdiwCredentialReader(
         verifier:
             signatureVerifier ?? PlatformP256CredentialSignatureVerifier(),
       ),
       _collectionIdFactory = collectionIdFactory ?? const Uuid().v4,
       _now = now ?? (() => DateTime.now().toUtc());

  /// Compatibility value required by the current TWDIW deployment.
  ///
  /// It is not a wallet identity or attestation. The issuer files the
  /// pre-authorized code under this value and rejects a third-party identifier.
  static const compatibilityClientId = 'moda_dw';
  static const _grantType =
      'urn:ietf:params:oauth:grant-type:pre-authorized_code';

  final WalletRepository _walletRepository;
  final TwdiwIssuerAuthorizer _authorizer;
  final TwdiwIssuerAuthorizerFactory? _authorizerFactory;
  final http.Client _http;
  final TwdiwCredentialStatusChecker _statusChecker;
  final SecureCredentialPayloadCodec _payloadCodec;
  final TwdiwHolderKeyFactory _holderKeyFactory;
  final TwdiwCredentialReader _credentialReader;
  final String Function() _collectionIdFactory;
  final DateTime Function() _now;

  Future<TwdiwCollectionReceipt> collect(String rawLink) async {
    // The production factory returns a new authorizer so one fresh trust-list
    // and current-chain snapshot is shared by both gates of this attempt, but
    // never reused by a later scan.
    final authorizer = _authorizerFactory?.call() ?? _authorizer;
    final link = TwdiwCredentialOfferLink.parse(rawLink);
    late final TwdiwCredentialOffer offer;
    TwdiwIssuerAuthorization? linkAuthorization;
    if (link is TwdiwCredentialOfferReference) {
      linkAuthorization = await authorizer.authorize(link.uri);
      offer = TwdiwCredentialOffer.parse(
        await _getJson(link.uri, step: 'fetch_offer'),
      );
    } else if (link is TwdiwCredentialOfferInline) {
      offer = TwdiwCredentialOffer.parse(_decodeObject(link.json, 'offer'));
    } else {
      throw const TwdiwOid4vciException(
        'invalid_offer_link',
        'Credential offer link is unsupported.',
      );
    }
    if (offer.requiresTransactionCode) {
      throw const TwdiwOid4vciException(
        'transaction_code_required',
        'This credential requires a transaction code that this flow does not collect.',
      );
    }

    final authorization = await authorizer.authorize(offer.credentialIssuer);
    if (linkAuthorization != null &&
        linkAuthorization.allOrganizationIds
            .intersection(authorization.allOrganizationIds)
            .isEmpty) {
      throw const TwdiwOid4vciException(
        'issuer_mismatch',
        'Offer reference and credential issuer belong to different organizations.',
      );
    }
    if (!authorization.registryVerified) {
      throw const TwdiwOid4vciException(
        'registry_unverified',
        'Issuer registry evidence is not verified.',
      );
    }

    final issuer = _canonicalIssuer(offer.credentialIssuer, authorization);
    final configurationId = offer.configurationIds.first;
    final metadata = await _getJson(
      _issuerEndpoint(issuer, '.well-known/openid-credential-issuer'),
      step: 'fetch_metadata',
    );
    final endpoint = Uri.tryParse(
      metadata['credential_endpoint']?.toString() ?? '',
    );
    if (!_sameOrigin(issuer, endpoint)) {
      throw const TwdiwOid4vciException(
        'credential_endpoint_mismatch',
        'Credential endpoint is outside the authorized issuer origin.',
      );
    }
    final supported = metadata['credential_configurations_supported'];
    if (supported is! Map || !supported.containsKey(configurationId)) {
      throw const TwdiwOid4vciException(
        'unsupported_credential',
        'Issuer metadata does not support the offered credential.',
      );
    }

    final token = await _postForm(_issuerEndpoint(issuer, 'token'), {
      'grant_type': _grantType,
      'pre-authorized_code': offer.preAuthorizedCode,
      'client_id': compatibilityClientId,
      'authorization_details': jsonEncode([
        {
          'type': 'openid_credential',
          'credential_configuration_id': configurationId,
        },
      ]),
    }, step: 'token');
    final accessToken = _requiredString(token, 'access_token');
    final nonce = _requiredString(token, 'c_nonce');
    final credentialIdentifier =
        _credentialIdentifier(token) ?? configurationId;

    final collectionId = _collectionIdFactory();
    if (collectionId.trim().isEmpty) {
      throw StateError('Collection ID factory returned an empty value.');
    }
    final holderKey = _holderKeyFactory(collectionId);
    var payloadStored = false;
    String? localCredentialId;
    try {
      final publicKey = await _requireHardwareKey(holderKey);
      final holderDid = JwkJcsDid.encodeX963(
        _decodeHex(publicKey.publicKeyHex),
      );
      final proof = await _proofJwt(
        issuer: issuer,
        nonce: nonce,
        holderDid: holderDid,
        holderKey: holderKey,
      );
      final response = await _postJson(
        endpoint!,
        {
          'credential_identifier': credentialIdentifier,
          'proofs': {
            'jwt': [proof],
          },
        },
        step: 'credential',
        bearer: accessToken,
      );
      final serialized = _issuedCredential(response);
      final credential = await _credentialReader.read(serialized, now: _now());
      if (!_constantTimeEqual(
        credential.holderKeyX963,
        _decodeHex(publicKey.publicKeyHex),
      )) {
        throw const TwdiwOid4vciException(
          'holder_binding_mismatch',
          'Issued credential is not bound to this card hardware key.',
        );
      }
      if (!authorization.allIssuerDids.any(
        (issuerDid) => JwkJcsDid.namesSameKey(credential.issuerDid, issuerDid),
      )) {
        throw const TwdiwOid4vciException(
          'untrusted_issuer',
          'Credential signature key does not match the trusted issuer record.',
        );
      }

      final status = credential.expiresAt.isAfter(_now())
          ? await _statusChecker.check(
              credential: credential,
              authorization: authorization,
            )
          : WalletCredentialStatus.expired;
      localCredentialId =
          'urn:elix:twdiw:${sha256.convert(utf8.encode(serialized))}';
      final sealed = await _payloadCodec.seal(
        credentialId: localCredentialId,
        payloadJson: jsonEncode({
          'format': 'twdiw_vcdm_sd_jwt_v1',
          'compact': serialized,
          'source_credential_id': credential.id,
          'configuration_id': configurationId,
          'holder_key_collection_id': collectionId,
          'client_id_compatibility_value': compatibilityClientId,
          'status_checked_at': status == WalletCredentialStatus.unchecked
              ? null
              : _now().toIso8601String(),
        }),
      );
      payloadStored = true;
      final now = _now();
      final metadataRecord = WalletCredential(
        credentialId: localCredentialId,
        issuerDid: credential.issuerDid,
        holderDid: credential.subjectDid,
        credentialType: 'TWDIWCredential:${credential.credentialType}',
        status: status,
        validFrom: credential.notBefore,
        validUntil: credential.expiresAt,
        displayName: _displayName(supported[configurationId]),
        createdAt: now,
        updatedAt: now,
      );
      await _walletRepository.saveCredential(
        metadata: metadataRecord,
        encryptedPayload: sealed.encodedPayload,
        encryptionVersion: sealed.encryptionVersion,
      );
      return TwdiwCollectionReceipt(
        credential: metadataRecord,
        acceptedClientId: compatibilityClientId,
        status: status,
      );
    } on Object {
      if (payloadStored && localCredentialId != null) {
        await _payloadCodec.delete(credentialId: localCredentialId);
      }
      await holderKey.delete();
      rethrow;
    }
  }

  Future<String> _proofJwt({
    required Uri issuer,
    required String nonce,
    required String holderDid,
    required DisposableHolderBindingKey holderKey,
  }) async {
    final header = _base64Json({
      'typ': 'openid4vci-proof+jwt',
      'alg': 'ES256',
      'kid': holderDid,
    });
    final audience = issuer.toString().endsWith('/')
        ? issuer.toString()
        : '${issuer.toString()}/';
    final payload = _base64Json({
      'iss': compatibilityClientId,
      'aud': audience,
      'iat': _now().millisecondsSinceEpoch ~/ 1000,
      'nonce': nonce,
    });
    final input = '$header.$payload';
    final signature = await holderKey.sign(utf8.encode(input));
    final jose = ecdsaDerSignatureToJose(_decodeHex(signature.hex));
    return '$input.${_base64Bytes(jose)}';
  }

  Future<IdentityPublicKey> _requireHardwareKey(
    HolderBindingKey holderKey,
  ) async {
    final key = await holderKey.ensureKey();
    if (key.algorithm != IdentityKeyAlgorithm.p256Sha256 ||
        key.custody != IdentityKeyCustody.hardware ||
        _decodeHex(key.publicKeyHex).length != 65) {
      throw const TwdiwOid4vciException(
        'hardware_key_required',
        'Government credentials require a hardware-backed P-256 key.',
      );
    }
    return key;
  }

  Uri _canonicalIssuer(Uri offered, TwdiwIssuerAuthorization authorization) {
    if (!_sameOrigin(offered, authorization.canonicalOrigin)) {
      throw const TwdiwOid4vciException(
        'issuer_mismatch',
        'Credential issuer origin does not match its trusted record.',
      );
    }
    return offered.replace(query: null, fragment: null, userInfo: '');
  }

  Uri _issuerEndpoint(Uri issuer, String suffix) {
    final base = issuer.path.endsWith('/')
        ? issuer.path.substring(0, issuer.path.length - 1)
        : issuer.path;
    return issuer.replace(path: '$base/$suffix', query: null, fragment: null);
  }

  Future<Map<Object?, Object?>> _getJson(
    Uri uri, {
    required String step,
  }) async {
    final request = http.Request('GET', uri)
      ..followRedirects = false
      ..headers['accept'] = 'application/json';
    return _sendJson(request, step: step);
  }

  Future<Map<Object?, Object?>> _postForm(
    Uri uri,
    Map<String, String> fields, {
    required String step,
  }) async {
    final request = http.Request('POST', uri)
      ..followRedirects = false
      ..headers['content-type'] = 'application/x-www-form-urlencoded'
      ..bodyFields = fields;
    return _sendJson(request, step: step);
  }

  Future<Map<Object?, Object?>> _postJson(
    Uri uri,
    Map<String, Object?> body, {
    required String step,
    String? bearer,
  }) async {
    final request = http.Request('POST', uri)
      ..followRedirects = false
      ..headers['content-type'] = 'application/json'
      ..headers['accept'] = 'application/json'
      ..body = jsonEncode(body);
    if (bearer != null) request.headers['authorization'] = 'Bearer $bearer';
    return _sendJson(request, step: step);
  }

  Future<Map<Object?, Object?>> _sendJson(
    http.BaseRequest request, {
    required String step,
  }) async {
    final response = await _http
        .send(request)
        .timeout(const Duration(seconds: 15));
    final bytes = <int>[];
    await for (final chunk in response.stream) {
      bytes.addAll(chunk);
      if (bytes.length > 1000000) {
        throw TwdiwOid4vciException(
          'response_too_large',
          'TWDIW $step response is too large.',
          statusCode: response.statusCode,
        );
      }
    }
    if (response.isRedirect ||
        response.statusCode < 200 ||
        response.statusCode >= 300) {
      throw TwdiwOid4vciException(
        response.isRedirect ? 'redirect_refused' : 'request_failed',
        'TWDIW $step request failed.',
        statusCode: response.statusCode,
      );
    }
    return _decodeObject(utf8.decode(bytes), step);
  }

  static Map<Object?, Object?> _decodeObject(String source, String step) {
    final Object? value;
    try {
      value = jsonDecode(source);
    } on FormatException {
      throw TwdiwOid4vciException(
        'malformed_response',
        'TWDIW $step response is not a JSON object.',
      );
    }
    if (value is! Map) {
      throw TwdiwOid4vciException(
        'malformed_response',
        'TWDIW $step response is not a JSON object.',
      );
    }
    return value;
  }

  static String _requiredString(Map<Object?, Object?> map, String name) {
    final value = map[name];
    if (value is String && value.isNotEmpty) return value;
    throw const TwdiwOid4vciException(
      'malformed_response',
      'TWDIW response is missing a required value.',
    );
  }

  static String? _credentialIdentifier(Map<Object?, Object?> token) {
    final details = token['authorization_details'];
    if (details is! List) return null;
    for (final detail in details) {
      final identifiers = detail is Map
          ? detail['credential_identifiers']
          : null;
      if (identifiers is List &&
          identifiers.isNotEmpty &&
          identifiers.first is String) {
        return identifiers.first as String;
      }
    }
    return null;
  }

  static String _issuedCredential(Map<Object?, Object?> response) {
    final direct = response['credential'];
    if (direct is String && direct.isNotEmpty) return direct;
    final credentials = response['credentials'];
    final first = credentials is List && credentials.isNotEmpty
        ? credentials.first
        : null;
    final nested = first is Map ? first['credential'] : null;
    if (nested is String && nested.isNotEmpty) return nested;
    throw const TwdiwOid4vciException(
      'malformed_credential_response',
      'Issuer did not return a credential.',
    );
  }

  static String _displayName(Object? configuration) {
    if (configuration is Map) {
      final display = configuration['display'];
      if (display is List) {
        for (final item in display) {
          if (item is Map && item['name'] is String) {
            return item['name'] as String;
          }
        }
      }
    }
    return '政府數位憑證';
  }
}

bool _safeHttps(Uri? uri) =>
    uri != null &&
    uri.scheme == 'https' &&
    uri.host.isNotEmpty &&
    uri.userInfo.isEmpty &&
    (!uri.hasPort || uri.port == 443) &&
    !uri.host.endsWith('.') &&
    RegExp(r'^[A-Za-z0-9.-]+$').hasMatch(uri.host) &&
    !uri.toString().toLowerCase().contains('%2e') &&
    !uri.toString().contains('/..') &&
    !uri.hasFragment;

bool _sameOrigin(Uri left, Uri? right) {
  if (!_safeHttps(left) || !_safeHttps(right)) return false;
  int port(Uri value) => value.hasPort ? value.port : 443;
  return left.host.toLowerCase() == right!.host.toLowerCase() &&
      port(left) == port(right);
}

List<int> _decodeHex(String value) {
  if (value.length.isOdd || !RegExp(r'^[0-9a-fA-F]+$').hasMatch(value)) {
    throw const FormatException('Invalid hexadecimal value.');
  }
  return [
    for (var index = 0; index < value.length; index += 2)
      int.parse(value.substring(index, index + 2), radix: 16),
  ];
}

bool _constantTimeEqual(List<int> left, List<int> right) {
  if (left.length != right.length) return false;
  var difference = 0;
  for (var index = 0; index < left.length; index++) {
    difference |= left[index] ^ right[index];
  }
  return difference == 0;
}

String _base64Json(Object? value) =>
    _base64Bytes(utf8.encode(jsonEncode(value)));
String _base64Bytes(List<int> value) =>
    base64Url.encode(value).replaceAll('=', '');
