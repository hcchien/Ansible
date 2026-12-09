import 'dart:convert';

import 'package:ansible_did/ansible_did.dart';
import 'package:test/test.dart';

void main() {
  final x = List<int>.generate(32, (index) => index);
  final y = List<int>.generate(32, (index) => 255 - index);

  test('encodes a canonical jwk_jcs-pub DID and decodes it', () {
    final did = JwkJcsDid.encodeCoordinates(x: x, y: y);

    expect(
      did,
      'did:key:z2dmzD81cgPx8Vki7JbuuMmFYrWPgYoytykUZ3eyqht1j9KboiBHF72a45rUXcbR9eM7U6s6jBEbGV5Q4RDuSZFirq4zzbGzVCDbGqg4HwXjAazQkHVH8Mf4sHi9obkYp92AQ9X5f77XrLxh6XqE4Rw7CUzy4gbF2hpezLk4sAQrBzHrVr',
    );
    final decoded = JwkJcsDid.decode(did);
    expect(decoded.x, x);
    expect(decoded.y, y);
    expect(decoded.x963, [0x04, ...x, ...y]);
  });

  test('accepts non-canonical external JWK member order', () {
    final canonical = JwkJcsDid.encodeCoordinates(x: x, y: y);
    final decoded = JwkJcsDid.decode(canonical);
    final nonCanonical = jsonEncode({
      'crv': 'P-256',
      'x': decoded.jwk['x'],
      'y': decoded.jwk['y'],
      'kty': 'EC',
    });
    final canonicalBytes = _base58Decode(
      canonical.substring('did:key:z'.length),
    );
    final external =
        'did:key:z${_base58Encode([...canonicalBytes.take(3), ...utf8.encode(nonCanonical)])}';

    final reparsed = JwkJcsDid.decode(external);
    expect(reparsed.x, x);
    expect(reparsed.y, y);
    expect(JwkJcsDid.canonicalize(external), canonical);
    expect(JwkJcsDid.namesSameKey(external, canonical), isTrue);
  });

  test('rejects another did:key multicodec and malformed coordinates', () {
    expect(() => JwkJcsDid.decode('did:key:z6MkhFake'), throwsFormatException);
    expect(
      () => JwkJcsDid.decodeJwk({
        'crv': 'P-256',
        'kty': 'EC',
        'x': 'AA',
        'y': 'AA',
      }),
      throwsFormatException,
    );
    expect(
      () => JwkJcsDid.decodeJwk({
        'crv': 'P-256',
        'kty': 'EC',
        'x': 'A+AA',
        'y': 'A_AA',
      }),
      throwsFormatException,
    );
  });
}

const _alphabet = '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz';

String _base58Encode(List<int> input) {
  final digits = <int>[0];
  for (final byte in input) {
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
  return digits.reversed.map((digit) => _alphabet[digit]).join();
}

List<int> _base58Decode(String value) {
  final bytes = <int>[0];
  for (final rune in value.runes) {
    final digit = _alphabet.indexOf(String.fromCharCode(rune));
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
  return bytes.reversed.toList();
}
