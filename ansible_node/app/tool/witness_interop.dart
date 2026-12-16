import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ansible_node/services/community_exchange.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void check(bool v) {
  if (!v) throw StateError('interop failed');
}

Future<void> main() async {
  final input = jsonDecode(await stdin.transform(utf8.decoder).join());
  final origin = Uri.parse(input['url']);
  check(origin.host == '127.0.0.1');
  final transport = http.Client();
  try {
    for (final j in input['jobs']) {
      Uint8List read(String k) => base64Url.decode(base64Url.normalize(j[k]));
      final WitnessGrant g = (
        ticket: read('ticket'),
        request: read('request'),
        response: read('response'),
        action: j['action'],
        expires: j['expires'],
      );
      int now = input['now'];
      bool sent = false;
      final proxy = MockClient((req) async {
        final forward = http.Request(req.method, req.url)
          ..followRedirects = false
          ..headers.addAll(req.headers)
          ..bodyBytes = req.bodyBytes;
        final res = await http.Response.fromStream(
          await transport.send(forward),
        );
        check(res.statusCode == 200);
        sent = true;
        if (j['mode'] == 'expired') now = g.expires;
        if (j['mode'] == 'tamper') res.bodyBytes[15] ^= 1;
        return res;
      });
      Map<String, dynamic>? r;
      try {
        r = await exchangeWitness(
          j['command'],
          g,
          origin,
          proxy,
          clock: () => now,
        );
      } on StateError catch (e) {
        check(e.message == 'verification_pending');
      }
      proxy.close();
      if (['write', 'read'].contains(j['mode'])) {
        check(
          r?['public'] == true &&
              r?['phase'] == 'active' &&
              r?['credential']['subject'] == 'did:example:holder',
        );
      } else {
        check(r == null);
      }
      check(
        sent &&
            [
              g.ticket,
              g.request,
              g.response,
            ].every((v) => v.every((b) => b == 0)),
      );
    }
  } finally {
    transport.close();
  }
}
