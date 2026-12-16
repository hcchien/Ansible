import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;

const _path = '/trusted-chain/v1/exchange';
typedef WitnessGrant = ({
  Uint8List ticket,
  Uint8List request,
  Uint8List response,
  int expires,
  String action,
});

/// The caller supplies a trusted Issuer origin and a fresh single-use grant.
/// Never retry a consumed ticket or follow redirects to another origin.
Future<Map<String, dynamic>> exchangeWitness(
  Map<String, dynamic> command,
  WitnessGrant grant,
  Uri issuer,
  http.Client client, {
  int Function()? clock,
}) async {
  final cipher = AesGcm.with256bits();
  void check(bool ok) {
    if (!ok) throw StateError('verification_pending');
  }

  void current() {
    final now = clock?.call() ?? DateTime.now().millisecondsSinceEpoch ~/ 1000;
    check(
      grant.expires > now &&
          grant.expires <= now + 120 &&
          grant.action == command['action'],
    );
  }

  final keys = [grant.ticket, grant.request, grant.response];
  try {
    current();
    check(
      issuer.userInfo.isEmpty &&
          issuer.host.isNotEmpty &&
          (issuer.scheme == 'https' ||
              (issuer.scheme == 'http' && issuer.host == '127.0.0.1')),
    );
    check(keys.every((k) => k.length == 32 && k.any((b) => b != 0)));
    final box = await cipher.encrypt(
      utf8.encode(jsonEncode(command)),
      secretKey: SecretKey(grant.request),
      aad: [...utf8.encode('elix:cv:request:v1:POST:$_path:'), ...grant.ticket],
    );
    final body = Uint8List.fromList([...grant.ticket, ...box.concatenation()]);
    final digest = await Sha256().hash(body);
    final req = http.Request('POST', issuer.resolve(_path))
      ..followRedirects = false
      ..headers['Content-Type'] = 'application/octet-stream'
      ..bodyBytes = body;
    current();
    final res = await client.send(req).timeout(const Duration(seconds: 15));
    check(
      res.statusCode == 200 &&
          res.headers['content-type'] == 'application/octet-stream',
    );
    final bytes = BytesBuilder();
    await for (final chunk in res.stream.timeout(const Duration(seconds: 15))) {
      check(bytes.length + chunk.length <= 16384);
      bytes.add(chunk);
    }
    final sealed = SecretBox.fromConcatenation(
      bytes.takeBytes(),
      nonceLength: 12,
      macLength: 16,
    );
    final plain = await cipher.decrypt(
      sealed,
      secretKey: SecretKey(grant.response),
      aad: [...utf8.encode('elix:cv:response:v1:'), ...digest.bytes],
    );
    current();
    return jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
  } catch (_) {
    throw StateError('verification_pending');
  } finally {
    for (final k in keys) {
      k.fillRange(0, k.length, 0);
    }
  }
}
