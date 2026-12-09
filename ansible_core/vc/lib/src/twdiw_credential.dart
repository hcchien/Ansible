// Portions of this implementation are derived from bonds-tw/backupTW-iOS
// (Apache License 2.0), TWDIWCredential.swift, upstream commit
// 413c827487624bcb5b0bdb93b1560910c2713f75. Modified for Dart and Elix.

import 'dart:convert';
import 'dart:typed_data';

import 'package:ansible_did/ansible_did.dart';
import 'package:crypto/crypto.dart';

/// A safe, non-sensitive reason why an external credential was rejected.
class TwdiwCredentialException implements Exception {
  const TwdiwCredentialException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'TwdiwCredentialException($code): $message';
}

class TwdiwDisclosure {
  const TwdiwDisclosure({
    required this.name,
    required this.value,
    required this.encoded,
    required this.digest,
  });

  final String name;
  final Object? value;
  final String encoded;
  final String digest;
}

class TwdiwStatusListEntry {
  const TwdiwStatusListEntry({
    required this.url,
    required this.index,
    required this.purpose,
  });

  final Uri url;
  final int index;
  final String purpose;
}

/// A verified TWDIW VCDM-shaped SD-JWT.
///
/// Verification establishes that the serialized credential was signed by the
/// key embedded in [issuerDid] and that every revealed disclosure was committed
/// by that signature. It does not establish that the issuer is trusted or that
/// the online status list is current; callers must apply those policies before
/// displaying the card as valid.
class TwdiwCredential {
  const TwdiwCredential({
    required this.serialized,
    required this.id,
    required this.issuerDid,
    required this.subjectDid,
    required this.credentialType,
    required this.notBefore,
    required this.expiresAt,
    required this.holderKeyX963,
    required this.commitments,
    required this.disclosures,
    this.status,
    this.schemaUrl,
    this.declaredKeySourceUrl,
    this.declaredKeyId,
  });

  final String serialized;
  final String id;
  final String issuerDid;
  final String subjectDid;
  final String credentialType;
  final DateTime notBefore;
  final DateTime expiresAt;
  final Uint8List holderKeyX963;
  final List<String> commitments;
  final List<TwdiwDisclosure> disclosures;
  final TwdiwStatusListEntry? status;
  final Uri? schemaUrl;

  /// Retained for diagnostics only. Credential verification never follows it.
  final Uri? declaredKeySourceUrl;
  final String? declaredKeyId;
}

abstract interface class P256CredentialSignatureVerifier {
  Future<bool> verify({
    required List<int> publicKeyX963,
    required List<int> message,
    required List<int> derSignature,
  });
}

class PlatformP256CredentialSignatureVerifier
    implements P256CredentialSignatureVerifier {
  PlatformP256CredentialSignatureVerifier({HardwareIdentityKey? platformKey})
    : _platformKey = platformKey ?? HardwareIdentityKey();

  final HardwareIdentityKey _platformKey;

  @override
  Future<bool> verify({
    required List<int> publicKeyX963,
    required List<int> message,
    required List<int> derSignature,
  }) {
    return _platformKey.verify(
      publicKeyHex: _hex(publicKeyX963),
      message: message,
      signatureHex: _hex(derSignature),
    );
  }
}

class TwdiwCredentialReader {
  TwdiwCredentialReader({required P256CredentialSignatureVerifier verifier})
    : _verifier = verifier;

  static const acceptedTypes = <String>{'vc+sd-jwt', 'dc+sd-jwt'};
  final P256CredentialSignatureVerifier _verifier;

  Future<TwdiwCredential> read(
    String serialized, {
    DateTime? now,
    Duration clockTolerance = const Duration(minutes: 2),
    bool enforceValidity = true,
  }) async {
    final sdParts = serialized.split('~');
    if (sdParts.isEmpty || sdParts.first.isEmpty) {
      throw const TwdiwCredentialException(
        'malformed_serialization',
        'Credential compact serialization is malformed.',
      );
    }
    final disclosureStrings = sdParts.skip(1).where((part) => part.isNotEmpty);
    final jwtParts = sdParts.first.split('.');
    if (jwtParts.length != 3 || jwtParts.any((part) => part.isEmpty)) {
      throw const TwdiwCredentialException(
        'malformed_serialization',
        'Credential JWT must contain three parts.',
      );
    }

    final header = _jsonObject(jwtParts[0], 'header');
    final payload = _jsonObject(jwtParts[1], 'payload');
    final algorithm = header['alg'];
    if (algorithm != 'ES256') {
      throw const TwdiwCredentialException(
        'unsupported_algorithm',
        'Only ES256 credentials are supported.',
      );
    }
    final mediaType = header['typ'];
    if (mediaType != null &&
        (mediaType is! String || !acceptedTypes.contains(mediaType))) {
      throw const TwdiwCredentialException(
        'unexpected_type',
        'Credential media type is not supported.',
      );
    }

    final issuerDid = _requiredString(payload, 'iss');
    final JwkJcsP256Key issuerKey;
    try {
      issuerKey = JwkJcsDid.decode(issuerDid);
    } on FormatException {
      throw const TwdiwCredentialException(
        'unresolvable_issuer',
        'Issuer DID does not contain a supported P-256 key.',
      );
    }

    final signature = _decodeBase64Url(jwtParts[2], 'signature');
    if (signature.length != 64) {
      throw const TwdiwCredentialException(
        'invalid_signature',
        'ES256 signature has an invalid length.',
      );
    }
    final validSignature = await _verifier.verify(
      publicKeyX963: issuerKey.x963,
      message: utf8.encode('${jwtParts[0]}.${jwtParts[1]}'),
      derSignature: _joseSignatureToDer(signature),
    );
    if (!validSignature) {
      throw const TwdiwCredentialException(
        'invalid_signature',
        'Credential signature is invalid.',
      );
    }

    final subjectDid = _requiredString(payload, 'sub');
    final cnf = _requiredMap(payload, 'cnf');
    final holderJwk = _requiredMap(cnf, 'jwk');
    final JwkJcsP256Key holderKey;
    try {
      holderKey = JwkJcsDid.decodeJwk(holderJwk);
      final subjectKey = JwkJcsDid.decode(subjectDid);
      if (!_constantTimeEqual(holderKey.x963, subjectKey.x963)) {
        throw const FormatException('Holder key does not match subject DID.');
      }
    } on FormatException {
      throw const TwdiwCredentialException(
        'holder_binding_mismatch',
        'Credential subject and holder-binding key do not match.',
      );
    }

    final vc = _requiredMap(payload, 'vc');
    final types = vc['type'];
    if (types is! List ||
        types.length < 2 ||
        types[1] is! String ||
        (types[1] as String).trim().isEmpty) {
      throw const TwdiwCredentialException(
        'missing_claim',
        'Credential type is missing.',
      );
    }
    final subject = _requiredMap(vc, 'credentialSubject');
    final digestAlgorithm = subject['_sd_alg'];
    if (digestAlgorithm != null && digestAlgorithm != 'sha-256') {
      throw const TwdiwCredentialException(
        'unsupported_digest_algorithm',
        'Only SHA-256 selective-disclosure digests are supported.',
      );
    }
    final rawCommitments = subject['_sd'] ?? const <Object?>[];
    if (rawCommitments is! List ||
        rawCommitments.any((item) => item is! String)) {
      throw const TwdiwCredentialException(
        'malformed_commitments',
        'Selective-disclosure commitments are malformed.',
      );
    }
    final commitments = rawCommitments.cast<String>();
    final committed = commitments.toSet();
    if (committed.length != commitments.length) {
      throw const TwdiwCredentialException(
        'duplicate_commitment',
        'Credential contains duplicate disclosure commitments.',
      );
    }

    final disclosures = <TwdiwDisclosure>[];
    final names = <String>{};
    final digests = <String>{};
    for (final encoded in disclosureStrings) {
      final digest = _base64UrlNoPadding(
        sha256.convert(utf8.encode(encoded)).bytes,
      );
      if (!committed.contains(digest)) {
        throw const TwdiwCredentialException(
          'uncommitted_disclosure',
          'Credential contains an uncommitted disclosure.',
        );
      }
      final decoded = _decodeDisclosure(encoded);
      final name = decoded[1] as String;
      if (!names.add(name) || !digests.add(digest)) {
        throw const TwdiwCredentialException(
          'duplicate_disclosure',
          'Credential contains a duplicate disclosure.',
        );
      }
      disclosures.add(
        TwdiwDisclosure(
          name: name,
          value: decoded[2],
          encoded: encoded,
          digest: digest,
        ),
      );
    }

    final notBefore = _numericDate(payload, 'nbf');
    final expiresAt = _numericDate(payload, 'exp');
    final currentTime = (now ?? DateTime.now()).toUtc();
    if (enforceValidity &&
        currentTime.add(clockTolerance).isBefore(notBefore)) {
      throw const TwdiwCredentialException(
        'not_yet_valid',
        'Credential is not valid yet.',
      );
    }
    if (enforceValidity &&
        !currentTime.subtract(clockTolerance).isBefore(expiresAt)) {
      throw const TwdiwCredentialException(
        'expired',
        'Credential has expired.',
      );
    }

    final rawId = payload['jti'] ?? vc['id'];
    final id = rawId is String && rawId.trim().isNotEmpty
        ? rawId
        : 'urn:sha256:${sha256.convert(utf8.encode(serialized))}';

    return TwdiwCredential(
      serialized: serialized,
      id: id,
      issuerDid: issuerDid,
      subjectDid: subjectDid,
      credentialType: types[1] as String,
      notBefore: notBefore,
      expiresAt: expiresAt,
      holderKeyX963: holderKey.x963,
      commitments: List.unmodifiable(commitments),
      disclosures: List.unmodifiable(disclosures),
      status: _statusEntry(vc['credentialStatus']),
      schemaUrl: _optionalHttpsUri(
        vc['credentialSchema'] is Map
            ? (vc['credentialSchema'] as Map)['id']
            : null,
      ),
      declaredKeySourceUrl: _optionalHttpsUri(header['jku']),
      declaredKeyId: header['kid'] is String ? header['kid'] as String : null,
    );
  }

  static Map<Object?, Object?> _jsonObject(String value, String part) {
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(_decodeBase64Url(value, part)));
    } on TwdiwCredentialException {
      rethrow;
    } on Object {
      throw TwdiwCredentialException(
        'malformed_$part',
        'Credential $part is not a JSON object.',
      );
    }
    if (decoded is! Map) {
      throw TwdiwCredentialException(
        'malformed_$part',
        'Credential $part is not a JSON object.',
      );
    }
    return decoded;
  }

  static Uint8List _decodeBase64Url(String value, String part) {
    if (value.isEmpty || !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(value)) {
      throw TwdiwCredentialException(
        'malformed_$part',
        'Credential $part is not valid base64url.',
      );
    }
    try {
      return Uint8List.fromList(base64Url.decode(base64Url.normalize(value)));
    } on FormatException {
      throw TwdiwCredentialException(
        'malformed_$part',
        'Credential $part is not valid base64url.',
      );
    }
  }

  static List<Object?> _decodeDisclosure(String encoded) {
    final Object? value;
    try {
      value = jsonDecode(utf8.decode(_decodeBase64Url(encoded, 'disclosure')));
    } on Object {
      throw const TwdiwCredentialException(
        'malformed_disclosure',
        'Selective disclosure is malformed.',
      );
    }
    if (value is! List ||
        value.length != 3 ||
        value[0] is! String ||
        (value[0] as String).isEmpty ||
        value[1] is! String ||
        (value[1] as String).isEmpty) {
      throw const TwdiwCredentialException(
        'malformed_disclosure',
        'Selective disclosure is malformed.',
      );
    }
    return value;
  }

  static String _requiredString(Map<Object?, Object?> map, String name) {
    final value = map[name];
    if (value is! String || value.trim().isEmpty) {
      throw const TwdiwCredentialException(
        'missing_claim',
        'Credential is missing a required claim.',
      );
    }
    return value;
  }

  static Map<Object?, Object?> _requiredMap(
    Map<Object?, Object?> map,
    String name,
  ) {
    final value = map[name];
    if (value is! Map) {
      throw const TwdiwCredentialException(
        'missing_claim',
        'Credential is missing a required claim.',
      );
    }
    return value;
  }

  static DateTime _numericDate(Map<Object?, Object?> map, String name) {
    final value = map[name];
    if (value is! num || !value.isFinite) {
      throw const TwdiwCredentialException(
        'missing_claim',
        'Credential validity period is missing.',
      );
    }
    return DateTime.fromMillisecondsSinceEpoch(
      (value.toDouble() * 1000).round(),
      isUtc: true,
    );
  }

  static TwdiwStatusListEntry? _statusEntry(Object? value) {
    if (value is! Map) return null;
    final rawUrl = value['statusListCredential'];
    final purpose = value['statusPurpose'];
    final rawIndex = value['statusListIndex'];
    final index = switch (rawIndex) {
      int number => number,
      num number => number.toInt(),
      String text => int.tryParse(text),
      _ => null,
    };
    final url = _optionalHttpsUri(rawUrl);
    if (url == null ||
        purpose is! String ||
        purpose.isEmpty ||
        index == null ||
        index < 0) {
      return null;
    }
    return TwdiwStatusListEntry(url: url, index: index, purpose: purpose);
  }

  static Uri? _optionalHttpsUri(Object? value) {
    if (value is! String) return null;
    final uri = Uri.tryParse(value);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
    return uri;
  }
}

Uint8List _joseSignatureToDer(List<int> signature) {
  List<int> integer(List<int> bytes) {
    var first = 0;
    while (first < bytes.length - 1 && bytes[first] == 0) {
      first++;
    }
    final value = bytes.sublist(first);
    final normalized = value.first & 0x80 == 0 ? value : [0, ...value];
    return [0x02, normalized.length, ...normalized];
  }

  final r = integer(signature.sublist(0, 32));
  final s = integer(signature.sublist(32, 64));
  return Uint8List.fromList([0x30, r.length + s.length, ...r, ...s]);
}

bool _constantTimeEqual(List<int> left, List<int> right) {
  if (left.length != right.length) return false;
  var difference = 0;
  for (var index = 0; index < left.length; index++) {
    difference |= left[index] ^ right[index];
  }
  return difference == 0;
}

String _base64UrlNoPadding(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('=', '');

String _hex(List<int> bytes) =>
    bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
