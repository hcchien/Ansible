import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ansible_did/ansible_did.dart';
import 'package:ansible_store/ansible_store.dart';
import 'package:ansible_vc/ansible_vc.dart';
import 'package:http/http.dart' as http;

import 'twdiw_oid4vci_client.dart';

/// Supplies status-list signing keys from an independently trusted source.
///
/// The TWDIW status JWT's `jku` is deliberately ignored: a document cannot
/// choose the key that authenticates itself. Returning an empty map means that
/// Elix has no anchor and must not contact the per-card status URL.
abstract interface class TwdiwTrustedStatusKeyResolver {
  Future<Map<String, Uint8List>> resolveTrustedKeys({
    required TwdiwCredential credential,
    required TwdiwIssuerAuthorization authorization,
  });
}

class TwdiwNoTrustedStatusKeys implements TwdiwTrustedStatusKeyResolver {
  const TwdiwNoTrustedStatusKeys();

  @override
  Future<Map<String, Uint8List>> resolveTrustedKeys({
    required TwdiwCredential credential,
    required TwdiwIssuerAuthorization authorization,
  }) async => const {};
}

/// Checks StatusList2021 only when its signing key is independently anchored.
///
/// As of the measured TWDIW deployment, `key-2` is present only at the URL in
/// the status JWT header and is absent from the issuer DID, official directory,
/// and registry record. The default resolver therefore returns no keys and the
/// honest result is [WalletCredentialStatus.unchecked].
class TwdiwOnlineStatusChecker implements TwdiwCredentialStatusChecker {
  TwdiwOnlineStatusChecker({
    required TwdiwTrustedStatusKeyResolver keyResolver,
    http.Client? httpClient,
    P256CredentialSignatureVerifier? signatureVerifier,
    DateTime Function()? now,
  }) : _keyResolver = keyResolver,
       _http = httpClient ?? http.Client(),
       _signatureVerifier =
           signatureVerifier ?? PlatformP256CredentialSignatureVerifier(),
       _now = now ?? (() => DateTime.now().toUtc());

  static const _maximumJwtBytes = 1024 * 1024;
  static const _maximumCompressedBytes = 512 * 1024;
  static const _maximumExpandedBytes = 4 * 1024 * 1024;

  final TwdiwTrustedStatusKeyResolver _keyResolver;
  final http.Client _http;
  final P256CredentialSignatureVerifier _signatureVerifier;
  final DateTime Function() _now;

  @override
  Future<WalletCredentialStatus> check({
    required TwdiwCredential credential,
    required TwdiwIssuerAuthorization authorization,
  }) async {
    final entry = credential.status;
    if (entry == null || entry.purpose != 'revocation') {
      return WalletCredentialStatus.unchecked;
    }
    final trustedKeys = await _keyResolver.resolveTrustedKeys(
      credential: credential,
      authorization: authorization,
    );
    if (trustedKeys.isEmpty) return WalletCredentialStatus.unchecked;
    if (!_isAllowedStatusUrl(entry.url, authorization.allowedOrigins)) {
      return WalletCredentialStatus.unchecked;
    }

    try {
      final compact = await _fetch(entry.url);
      final parts = compact.split('.');
      if (parts.length != 3 || parts.any((part) => part.isEmpty)) {
        return WalletCredentialStatus.unchecked;
      }
      final header = _object(parts[0]);
      final payload = _object(parts[1]);
      if (header['alg'] != 'ES256' || header['kid'] is! String) {
        return WalletCredentialStatus.unchecked;
      }
      final publicKey = trustedKeys[header['kid'] as String];
      if (publicKey == null || publicKey.length != 65) {
        return WalletCredentialStatus.unchecked;
      }
      final signature = _decode(parts[2]);
      if (signature.length != 64 ||
          !await _signatureVerifier.verify(
            publicKeyX963: publicKey,
            message: utf8.encode('${parts[0]}.${parts[1]}'),
            derSignature: _joseToDer(signature),
          )) {
        return WalletCredentialStatus.unchecked;
      }
      final issuer = payload['iss'];
      if (issuer is! String ||
          !authorization.allIssuerDids.any(
            (trustedDid) => JwkJcsDid.namesSameKey(issuer, trustedDid),
          )) {
        return WalletCredentialStatus.unchecked;
      }
      final notBefore = _epoch(payload['nbf']);
      final expires = _epoch(payload['exp']);
      final now = _now();
      if (notBefore == null || expires == null || !expires.isAfter(notBefore)) {
        return WalletCredentialStatus.unchecked;
      }
      if (now.isBefore(notBefore.subtract(const Duration(minutes: 2)))) {
        return WalletCredentialStatus.unchecked;
      }
      if (!now.isBefore(expires)) return WalletCredentialStatus.stale;

      final vc = payload['vc'];
      final subject = vc is Map ? vc['credentialSubject'] : null;
      if (subject is! Map || subject['statusPurpose'] != entry.purpose) {
        return WalletCredentialStatus.unchecked;
      }
      final encoded = subject['encodedList'];
      if (encoded is! String || encoded.isEmpty) {
        return WalletCredentialStatus.unchecked;
      }
      final compressed = _decode(
        encoded.startsWith('u') ? encoded.substring(1) : encoded,
      );
      if (compressed.length > _maximumCompressedBytes) {
        return WalletCredentialStatus.unchecked;
      }
      final expanded = gzip.decode(compressed);
      if (expanded.length < 16 * 1024 ||
          expanded.length > _maximumExpandedBytes ||
          entry.index >= expanded.length * 8) {
        return WalletCredentialStatus.unchecked;
      }
      // StatusList2021 numbers the left-most (most significant) bit as zero.
      final mask = 1 << (7 - entry.index % 8);
      return expanded[entry.index ~/ 8] & mask == 0
          ? WalletCredentialStatus.active
          : WalletCredentialStatus.revoked;
    } on Object {
      return WalletCredentialStatus.unchecked;
    }
  }

  Future<String> _fetch(Uri url) async {
    final request = http.Request('GET', url)
      ..followRedirects = false
      ..headers.addAll({
        'accept': 'application/statuslist+jwt, application/jwt, text/plain',
        'cache-control': 'no-cache, no-store',
        'pragma': 'no-cache',
      });
    final response = await _http
        .send(request)
        .timeout(const Duration(seconds: 15));
    final bytes = <int>[];
    await for (final chunk in response.stream) {
      bytes.addAll(chunk);
      if (bytes.length > _maximumJwtBytes) {
        throw const FormatException('Status list is too large.');
      }
    }
    if (response.isRedirect ||
        response.statusCode < 200 ||
        response.statusCode >= 300) {
      throw const FormatException('Status list request failed.');
    }
    return utf8.decode(bytes).trim();
  }
}

bool _isAllowedStatusUrl(Uri url, Set<String> allowedOrigins) {
  if (url.scheme != 'https' ||
      url.host.isEmpty ||
      url.userInfo.isNotEmpty ||
      url.hasFragment ||
      (url.hasPort && url.port != 443) ||
      url.host.endsWith('.') ||
      !RegExp(r'^[A-Za-z0-9.-]+$').hasMatch(url.host) ||
      url.toString().toLowerCase().contains('%2e') ||
      url.toString().contains('/..')) {
    return false;
  }
  final origin = Uri(scheme: 'https', host: url.host.toLowerCase()).toString();
  return allowedOrigins.contains(origin);
}

Map<Object?, Object?> _object(String encoded) {
  final value = jsonDecode(utf8.decode(_decode(encoded)));
  if (value is! Map) throw const FormatException('JWT part is not an object.');
  return value;
}

Uint8List _decode(String encoded) =>
    Uint8List.fromList(base64Url.decode(base64Url.normalize(encoded)));

DateTime? _epoch(Object? value) {
  if (value is! num || !value.isFinite || value != value.roundToDouble()) {
    return null;
  }
  return DateTime.fromMillisecondsSinceEpoch(value.toInt() * 1000, isUtc: true);
}

List<int> _joseToDer(List<int> signature) {
  final r = _derInteger(signature.sublist(0, 32));
  final s = _derInteger(signature.sublist(32));
  final body = <int>[
    0x02,
    ..._derLength(r.length),
    ...r,
    0x02,
    ..._derLength(s.length),
    ...s,
  ];
  return [0x30, ..._derLength(body.length), ...body];
}

List<int> _derInteger(List<int> bytes) {
  var first = 0;
  while (first < bytes.length - 1 && bytes[first] == 0) {
    first++;
  }
  final value = bytes.sublist(first);
  return value.first & 0x80 == 0 ? value : [0, ...value];
}

List<int> _derLength(int length) {
  if (length < 0x80) return [length];
  if (length <= 0xff) return [0x81, length];
  return [0x82, length >> 8, length & 0xff];
}
