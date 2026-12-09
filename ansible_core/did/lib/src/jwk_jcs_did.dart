// Portions of this implementation are derived from bonds-tw/backupTW-iOS
// (Apache License 2.0), JWKDIDKey.swift, upstream commit
// 413c827487624bcb5b0bdb93b1560910c2713f75. Modified for Dart and Elix.

import 'dart:convert';
import 'dart:typed_data';

/// A decoded `jwk_jcs-pub` P-256 key.
class JwkJcsP256Key {
  const JwkJcsP256Key({required this.x, required this.y});

  final Uint8List x;
  final Uint8List y;

  Uint8List get x963 => Uint8List.fromList([0x04, ...x, ...y]);

  Map<String, String> get jwk => {
    'crv': 'P-256',
    'kty': 'EC',
    'x': _base64UrlNoPadding(x),
    'y': _base64UrlNoPadding(y),
  };
}

/// Encodes and decodes TWDIW's `did:key` spelling for P-256 JWKs.
///
/// The multicodec is `jwk_jcs-pub` (`0xEB51`, unsigned varint bytes
/// `d1 d6 03`). Elix always emits canonical JCS member order, but accepts a
/// non-canonical JSON member order when decoding an external holder DID. Member
/// order is not a security boundary; coordinates and the issuer trust record
/// are.
abstract final class JwkJcsDid {
  static const _prefix = <int>[0xd1, 0xd6, 0x03];
  static const _base58Alphabet =
      '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz';

  static String encodeX963(List<int> publicKey) {
    if (publicKey.length != 65 || publicKey.first != 0x04) {
      throw const FormatException(
        'Expected an uncompressed 65-byte P-256 public key.',
      );
    }
    return encodeCoordinates(
      x: publicKey.sublist(1, 33),
      y: publicKey.sublist(33, 65),
    );
  }

  static String encodeCoordinates({
    required List<int> x,
    required List<int> y,
  }) {
    if (x.length != 32 || y.length != 32) {
      throw const FormatException('P-256 JWK coordinates must be 32 bytes.');
    }
    // This literal order is RFC 8785/JCS order for these four member names.
    final canonical =
        '{"crv":"P-256","kty":"EC","x":"${_base64UrlNoPadding(x)}",'
        '"y":"${_base64UrlNoPadding(y)}"}';
    return 'did:key:z${_base58Encode([..._prefix, ...utf8.encode(canonical)])}';
  }

  static JwkJcsP256Key decode(String did) {
    const marker = 'did:key:z';
    if (!did.startsWith(marker) || did.length == marker.length) {
      throw const FormatException('Expected a base58btc did:key.');
    }
    if (did.length - marker.length > 1024) {
      throw const FormatException('DID exceeds the supported size limit.');
    }
    final decoded = _base58Decode(did.substring(marker.length));
    if (decoded.length <= _prefix.length ||
        !_prefix.indexed.every((entry) => decoded[entry.$1] == entry.$2)) {
      throw const FormatException('DID is not a jwk_jcs-pub key.');
    }
    final payload = utf8.decode(decoded.sublist(_prefix.length));
    final Object? value;
    try {
      value = jsonDecode(payload);
    } on FormatException {
      throw const FormatException('DID JWK payload is not valid JSON.');
    }
    if (value is! Map || value['crv'] != 'P-256' || value['kty'] != 'EC') {
      throw const FormatException('DID JWK is not a P-256 EC key.');
    }
    final x = _decodeCoordinate(value['x']);
    final y = _decodeCoordinate(value['y']);
    return JwkJcsP256Key(x: x, y: y);
  }

  /// Returns the single canonical spelling for the key named by [did].
  ///
  /// External TWDIW holder DIDs have historically used a non-JCS JSON member
  /// order. Compare canonical forms rather than the received strings.
  static String canonicalize(String did) {
    final key = decode(did);
    return encodeCoordinates(x: key.x, y: key.y);
  }

  static bool namesSameKey(String left, String right) {
    return canonicalize(left) == canonicalize(right);
  }

  static JwkJcsP256Key decodeJwk(Map<Object?, Object?> value) {
    if (value['crv'] != 'P-256' || value['kty'] != 'EC') {
      throw const FormatException('JWK is not a P-256 EC key.');
    }
    return JwkJcsP256Key(
      x: _decodeCoordinate(value['x']),
      y: _decodeCoordinate(value['y']),
    );
  }

  static Uint8List _decodeCoordinate(Object? value) {
    if (value is! String ||
        value.isEmpty ||
        !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(value)) {
      throw const FormatException('JWK coordinate must be a string.');
    }
    final bytes = base64Url.decode(base64Url.normalize(value));
    if (bytes.length != 32) {
      throw const FormatException('P-256 JWK coordinate must be 32 bytes.');
    }
    return Uint8List.fromList(bytes);
  }

  static String _base58Encode(List<int> input) {
    if (input.isEmpty) return '';
    var zeroes = 0;
    while (zeroes < input.length && input[zeroes] == 0) {
      zeroes++;
    }
    final digits = <int>[0];
    for (final byte in input.skip(zeroes)) {
      var carry = byte;
      for (var i = 0; i < digits.length; i++) {
        carry += digits[i] << 8;
        digits[i] = carry % 58;
        carry ~/= 58;
      }
      while (carry > 0) {
        digits.add(carry % 58);
        carry ~/= 58;
      }
    }
    final out = StringBuffer();
    for (var i = 0; i < zeroes; i++) {
      out.write('1');
    }
    for (final digit in digits.reversed) {
      out.write(_base58Alphabet[digit]);
    }
    return out.toString();
  }

  static Uint8List _base58Decode(String value) {
    if (value.isEmpty) return Uint8List(0);
    var zeroes = 0;
    while (zeroes < value.length && value[zeroes] == '1') {
      zeroes++;
    }
    final bytes = <int>[0];
    for (final rune in value.runes.skip(zeroes)) {
      final digit = _base58Alphabet.indexOf(String.fromCharCode(rune));
      if (digit < 0) {
        throw const FormatException('Invalid base58btc character.');
      }
      var carry = digit;
      for (var i = 0; i < bytes.length; i++) {
        carry += bytes[i] * 58;
        bytes[i] = carry & 0xff;
        carry >>= 8;
      }
      while (carry > 0) {
        bytes.add(carry & 0xff);
        carry >>= 8;
      }
    }
    return Uint8List.fromList([
      ...List<int>.filled(zeroes, 0),
      ...bytes.reversed,
    ]);
  }
}

String _base64UrlNoPadding(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('=', '');
