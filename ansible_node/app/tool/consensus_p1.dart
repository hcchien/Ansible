// ExUnit passes short-lived loopback test sessions via stdin. No responses leave the client.
import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:ansible_node/services/consensus_crypto.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

Future<void> main() async {
  final lines = StreamIterator(
    stdin.transform(utf8.decoder).transform(const LineSplitter()),
  );
  await lines.moveNext();
  final input = jsonDecode(lines.current);
  final api = Uri.parse(input['relay'] + input['path']);
  if (api.host != '127.0.0.1') throw StateError('loopback only');
  String token = input['token'];
  Future<dynamic> send(
    String suffix,
    Map body, {
    String method = 'POST',
  }) async {
    final request = http.Request(method, Uri.parse('$api$suffix'))
      ..followRedirects = false
      ..headers.addAll({
        'authorization': 'Bearer $token',
        'content-type': 'application/json',
      })
      ..body = jsonEncode(body);
    final response = await http.Response.fromStream(await request.send());
    if (response.statusCode != 200) throw StateError('request failed');
    return jsonDecode(response.body);
  }

  final pair = await ConsensusCrypto.x.newKeyPair();
  final receiver = await ConsensusCrypto.publicKey(pair);
  final nonce = (await send('/reauth', {'receiver': receiver}))['nonce'];
  stdout.writeln('reauth');
  await lines.moveNext();
  token = lines.current;
  final rows = (await send('/responses/mine', {
    'receiver': receiver,
    'nonce': nonce,
    'reauth_proof': 'new_session',
  }))['responses'];
  final seen = <int>{};
  for (final row in rows) {
    seen.add(
      await ConsensusCrypto.open(
        pair,
        [
          'mine',
          api.pathSegments.last,
          row['statement_id'],
          nonce,
          row['version'],
        ].join('/'),
        row['box'],
      ),
    );
  }
  if (rows.length != 3 || seen.length != 3) {
    throw StateError('invalid client readback');
  }
  final key = await send('/response-key', {});
  final sid = rows.first['statement_id'];
  final box = await ConsensusCrypto.seal(
    key['peer'],
    [api.pathSegments.last, sid, key['participant_key'], 2, 1].join('/'),
    2,
  );
  await send('/statements/$sid/vote', {
    'key_id': 1,
    'mode': 'consensus_v1',
    'intent_id': const Uuid().v4(),
    'consent': true,
    'supersedes': 1,
    'box': box,
  }, method: 'PUT');
  stdout.writeln('ok');
  await lines.cancel();
}
