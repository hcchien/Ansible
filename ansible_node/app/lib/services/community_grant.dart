import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;

import 'community_exchange.dart';
import 'community_client.dart';

const _domain = 'elix:cv:grant:v1';
String _token(List<int> b) => base64Url.encode(b).replaceAll('=', '');

/// Only a salted digest goes to Relay. The intended operation, installation
/// public key and DeviceCheck tokens travel in the encrypted Issuer envelope.
Future<WitnessGrant> obtainCommunityGrant({
  required Uri issuer,
  required List<int> transportKey,
  required http.Client client,
  required String action,
  required String device,
  required Future<String> Function(String) authorize,
  required Future<String> Function() recall,
  required WitnessSigner sign,
}) async {
  void check(bool ok) {
    if (!ok) throw StateError('verification_pending');
  }

  check(
    issuer.scheme == 'https' &&
        issuer.host.isNotEmpty &&
        issuer.userInfo.isEmpty &&
        transportKey.length == 32,
  );
  final enroll = {'apply', 'transfer'}.contains(action);
  final needsDevice =
      enroll || {'challenge', 'scan', 'confirm'}.contains(action);
  final random = Random.secure();
  final request = Uint8List.fromList(
    utf8.encode(
      jsonEncode({
        'action': action,
        'device': device,
        'token': needsDevice ? await recall() : '',
        'update': enroll ? await recall() : '',
        'salt': _token(List.generate(32, (_) => random.nextInt(256))),
      }),
    ),
  );
  final digest = await Sha256().hash(request);
  final auth = await authorize(_token(digest.bytes));
  final signature = await sign(
    Uint8List.fromList(utf8.encode('$_domain:$auth')),
  );
  check(signature.length == 64);
  final payload = Uint8List.fromList(
    utf8.encode(
      jsonEncode({
        'authorization': auth,
        'request': base64.encode(request),
        'signature': base64.encode(signature),
      }),
    ),
  );
  request.fillRange(0, request.length, 0);
  final exchange = X25519();
  final pair = await exchange.newKeyPair();
  final shared = await exchange.sharedSecretKey(
    keyPair: pair,
    remotePublicKey: SimplePublicKey(transportKey, type: KeyPairType.x25519),
  );
  final header = [
    ...utf8.encode('ELIXCV01'),
    ...(await pair.extractPublicKey()).bytes,
  ];
  Future<SecretKey> key(String direction) async => SecretKey(
    (await Hmac.sha256().calculateMac([
      ...utf8.encode('$_domain:$direction:'),
      ...header,
    ], secretKey: shared)).bytes,
  );
  final cipher = AesGcm.with256bits();
  final sealed = await cipher.encrypt(
    payload,
    secretKey: await key('request'),
    aad: header,
  );
  payload.fillRange(0, payload.length, 0);
  final body = Uint8List.fromList([...header, ...sealed.concatenation()]);
  check(body.length <= 8192);
  final req = http.Request('POST', issuer.resolve('/trusted-chain/v1/exchange'))
    ..followRedirects = false
    ..headers['Content-Type'] = 'application/octet-stream'
    ..bodyBytes = body;
  final response = await client.send(req).timeout(const Duration(seconds: 15));
  if (response.statusCode == 503) {
    await response.stream.drain<void>().timeout(const Duration(seconds: 5));
    throw StateError('community_unavailable');
  }
  check(
    response.statusCode == 200 &&
        response.headers['content-type'] == 'application/octet-stream',
  );
  final bytes = BytesBuilder();
  await for (final part in response.stream.timeout(
    const Duration(seconds: 15),
  )) {
    check(bytes.length + part.length <= 1024);
    bytes.add(part);
  }
  final clear = await cipher.decrypt(
    SecretBox.fromConcatenation(
      bytes.takeBytes(),
      nonceLength: 12,
      macLength: 16,
    ),
    secretKey: await key('response'),
    aad: (await Sha256().hash(body)).bytes,
  );
  final map = jsonDecode(utf8.decode(clear));
  return (
    ticket: base64.decode(map['id']),
    request: base64.decode(map['request']),
    response: base64.decode(map['response']),
    expires: map['expires'] as int,
    action: action,
  );
}
