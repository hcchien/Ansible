import 'dart:convert';

import 'package:cryptography/cryptography.dart';

class ConsensusCrypto {
  static final x = X25519();
  static final aes = AesGcm.with256bits();
  static List<int> _aad(String scope) =>
      utf8.encode('elix:consensus:v1:$scope');
  static Future<String> publicKey(SimpleKeyPair pair) async =>
      base64Encode((await pair.extractPublicKey()).bytes);
  static Future<SecretKey> _key(
    SimpleKeyPair pair,
    String peer,
    String scope,
  ) async {
    final shared = await x.sharedSecretKey(
      keyPair: pair,
      remotePublicKey: SimplePublicKey(
        base64Decode(peer),
        type: KeyPairType.x25519,
      ),
    );
    return Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: shared,
      nonce: List.filled(32, 0),
      info: _aad(scope),
    );
  }

  static Future<Map<String, dynamic>> seal(
    String peer,
    String scope,
    int choice,
  ) async {
    if (choice < 0 || choice > 2) throw ArgumentError();
    final pair = await x.newKeyPair();
    final box = await aes.encrypt(
      [choice],
      secretKey: await _key(pair, peer, scope),
      aad: _aad(scope),
    );
    return {
      'epk': await publicKey(pair),
      'iv': base64Encode(box.nonce),
      'ciphertext': base64Encode([...box.cipherText, ...box.mac.bytes]),
    };
  }

  static Future<int> open(
    SimpleKeyPair receiver,
    String scope,
    Map<String, dynamic> box,
  ) async {
    final data = base64Decode(box['ciphertext']);
    if (data.length != 17) throw const FormatException();
    final plain = await aes.decrypt(
      SecretBox(
        data.sublist(0, 1),
        nonce: base64Decode(box['iv']),
        mac: Mac(data.sublist(1)),
      ),
      secretKey: await _key(receiver, box['epk'], scope),
      aad: _aad(scope),
    );
    if (plain.length != 1 || plain.single > 2) throw const FormatException();
    return plain.single;
  }
}
