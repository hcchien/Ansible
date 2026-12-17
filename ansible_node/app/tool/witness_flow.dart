import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;
import 'package:ansible_node/services/community_client.dart';

void check(bool ok) {
  if (!ok) throw StateError('synthetic workflow failed');
}

Future<void> main() async {
  final ed = Ed25519();
  final pairs = await Future.wait(List.generate(3, (_) => ed.newKeyPair()));
  final keys = await Future.wait(pairs.map((p) => p.extractPublicKey()));
  stdout.writeln(jsonEncode(keys.map((k) => base64Encode(k.bytes)).toList()));
  final data = jsonDecode(await stdin.transform(utf8.decoder).join());
  final origin = Uri.parse(data['url']);
  check(origin.host == '127.0.0.1');
  final httpClient = http.Client();
  CommunityClient client(int index) {
    final user = data['actors'][index];
    return CommunityClient(
      issuer: origin,
      issuerDid: data['issuer'],
      verifyKey: base64Decode(data['verifyKey']),
      httpClient: httpClient,
      did: user['did'],
      device: user['device'],
      clock: () => data['now'],
      sign: (message) async =>
          (await ed.sign(message, keyPair: pairs[index])).bytes,
      authorize: (action) async {
        final row = user['tickets'][action].removeAt(0);
        Uint8List read(String k) => base64Decode(row[k]);
        return (
          ticket: read('id'),
          request: read('request'),
          response: read('response'),
          action: action,
          expires: row['expires'] as int,
        );
      },
    );
  }

  try {
    final holder = client(0), first = client(1), second = client(2);
    var state = await holder.apply(accept: true);
    check(state['progress'] == 0);
    String? receipt;
    for (final (i, witness) in [first, second].indexed) {
      final qr = await holder.challenge(state['application'], state['version']);
      final token = qr['challenge'];
      final scan = await witness.scan(token);
      check(scan['handle'] == 'holder' && scan['code'] == qr['code']);
      final pending = await holder.me();
      check(
        pending['version'] == scan['version'] && pending['challenge'] == token,
      );
      await holder.confirm(
        token,
        pending['code'],
        pending['version'],
        accept: true,
      );
      final ack = await witness.confirm(
        token,
        scan['code'],
        scan['version'],
        accept: true,
      );
      check(
        ack['used'] == 1 &&
            ack['receipts'].length == 1 &&
            ack['credential'] == null,
      );
      if (i == 0) {
        receipt = ack['receipts'].first;
      } else {
        check(!ack['receipts'].contains(receipt));
      }
      state = await holder.me();
      check(state['progress'] == i + 1 && state['public'] == false);
    }
    check(
      state['phase'] == 'active' &&
          state['credential']['subject'] == holder.did,
    );
    final vc = state['credential'];
    for (final change in [
      {'issuer': 'other'},
      {'subject': 'other'},
      {'status': 'wrong'},
      {'extra': 'relation'},
      {'proof': 'wrong'},
    ]) {
      check(
        !await verifyCommunityCredential(
          {
            ...state,
            'credential': <String, dynamic>{...vc, ...change},
          },
          holder.did,
          holder.issuerDid,
          holder.verifyKey,
          data['now'],
        ),
      );
    }
    check(
      !await verifyCommunityCredential(
        state,
        holder.did,
        holder.issuerDid,
        holder.verifyKey,
        state['until'],
      ),
    );
    state = await holder.visibility(state['version'], true);
    check(state['public'] == true);
    state = await holder.visibility(state['version'], false);
    check(state['public'] == false);
    await first.withdraw(receipt!);
    state = await holder.me();
    check(state['phase'] == 'cooldown' && state['credential'] == null);
    holder.invalidate();
    try {
      await holder.me();
      throw Exception('unexpected read');
    } on StateError catch (e) {
      check(e.message == 'session_changed');
    }
  } finally {
    httpClient.close();
  }
}
