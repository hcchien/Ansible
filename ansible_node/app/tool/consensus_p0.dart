import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';

// Synthetic CLI probe. Never print a recovered answer.
final x = X25519();
final aes = AesGcm.with256bits();
List<int> context(String scope) => utf8.encode('elix:consensus:v1:$scope');
Future<SecretKey> derive(SimpleKeyPair pair, String peer, String scope) async {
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
    info: context(scope),
  );
}

Future<String> pub(SimpleKeyPair pair) async =>
    base64Encode((await pair.extractPublicKey()).bytes);
Future<void> main() async {
  final ephemeral = await x.newKeyPair();
  final receiver = await x.newKeyPair();
  final input = stdin.transform(utf8.decoder).transform(const LineSplitter());
  await for (final line in input) {
    final m = jsonDecode(line);
    final String scope = m['scope'];
    if (m['peer'] != null) {
      final box = await aes.encrypt(
        [1],
        secretKey: await derive(ephemeral, m['peer'], scope),
        aad: context(scope),
      );
      stdout.writeln(
        jsonEncode({
          'receiver': await pub(receiver),
          'box': {
            'epk': await pub(ephemeral),
            'iv': base64Encode(box.nonce),
            'ciphertext': base64Encode([...box.cipherText, ...box.mac.bytes]),
          },
        }),
      );
    } else {
      final box = m['box'];
      final data = base64Decode(box['ciphertext']);
      final plain = await aes.decrypt(
        SecretBox(
          data.sublist(0, 1),
          nonce: base64Decode(box['iv']),
          mac: Mac(data.sublist(1)),
        ),
        secretKey: await derive(receiver, box['epk'], scope),
        aad: context(scope),
      );
      if (plain.length != 1 || plain.single != 1) {
        throw StateError('invalid readback');
      }
      stdout.writeln('true');
      return;
    }
  }
}
