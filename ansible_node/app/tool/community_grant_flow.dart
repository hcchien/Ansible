// A synthetic, loopback-only bridge. Never pass a real account or device proof.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ansible_node/services/community_grant.dart';
import 'package:ansible_node/services/community_exchange.dart';

Future<void> main() async {
  final lines = StreamIterator(
    stdin.transform(utf8.decoder).transform(const LineSplitter()),
  );
  Future<dynamic> input() async {
    if (!await lines.moveNext()) throw StateError('missing fixture');
    return jsonDecode(lines.current);
  }

  final config = await input();
  final ed = Ed25519();
  final pair = await ed.newKeyPair();
  final key = await pair.extractPublicKey();
  final device = base64Url.encode(key.bytes).replaceAll('=', '');
  final client = MockClient((req) async {
    if (req.url.host != 'isolated.invalid' ||
        req.url.path != '/trusted-chain/v1/exchange') {
      throw StateError('unexpected endpoint');
    }
    stdout.writeln(jsonEncode({'body': base64Encode(req.bodyBytes)}));
    return http.Response.bytes(
      base64Decode(await input()),
      200,
      headers: {'content-type': 'application/octet-stream'},
    );
  });
  final uri = Uri.parse('https://isolated.invalid');
  final grant = await obtainCommunityGrant(
    issuer: uri,
    transportKey: base64Decode(config['key']),
    client: client,
    action: 'me',
    device: device,
    authorize: (digest) async {
      stdout.writeln(jsonEncode({'digest': digest, 'key': device}));
      return await input() as String;
    },
    recall: () => throw StateError('unnecessary recall'),
    sign: (Uint8List v) async => (await ed.sign(v, keyPair: pair)).bytes,
  );
  final result = await exchangeWitness({'action': 'me'}, grant, uri, client);
  if (result['phase'] != 'none' || result.containsKey('credential')) {
    throw StateError('bad result');
  }
  client.close();
  await lines.cancel();
}
