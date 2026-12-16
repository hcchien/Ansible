import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'community_exchange.dart';

typedef WitnessResult = Map<String, dynamic>;
typedef WitnessSigner = Future<List<int>> Function(Uint8List payload);
typedef WitnessAuthorize = Future<WitnessGrant> Function(String action);

/// Account-scoped instance. The signer never hands private key material to
/// this client. Recreate on account change and invalidate the old instance.
class CommunityClient {
  CommunityClient({
    required this.issuer,
    required this.httpClient,
    required this.did,
    required this.device,
    required this.authorize,
    required this.sign,
    this.clock,
  });
  final Uri issuer;
  final http.Client httpClient;
  final String did, device;
  final WitnessAuthorize authorize;
  final WitnessSigner sign;
  final int Function()? clock;
  bool _closed = false;
  void invalidate() {
    _closed = true;
  }

  void _current() {
    if (_closed) throw StateError('session_changed');
  }

  int _now() => clock?.call() ?? DateTime.now().millisecondsSinceEpoch ~/ 1000;
  String _token(List<int> v) => base64Url.encode(v).replaceAll('=', '');

  Future<WitnessResult> _invoke(
    String action, {
    int version = 0,
    String? target,
    String? code,
    bool? accept,
    bool? visible,
  }) async {
    _current();
    final body = <String, dynamic>{'action': action};
    if (action != 'me') {
      final rng = Random.secure();
      final unsigned = <String, dynamic>{
        'at': _now(),
        'action': action,
        'intent_id': _token(List.generate(32, (_) => rng.nextInt(256))),
        'version': version,
        if (target != null) 'target': target,
        if (code != null) 'code': code,
        if (accept == true) 'accept': true,
        if (visible == true) 'public': true,
      };
      final message = jsonEncode(['elix:cv:v1', did, device, unsigned])
          .replaceAll('&', r'\u0026')
          .replaceAll('<', r'\u003c')
          .replaceAll('>', r'\u003e')
          .replaceAll('\u2028', r'\u2028')
          .replaceAll('\u2029', r'\u2029');
      final signature = await sign(Uint8List.fromList(utf8.encode(message)));
      _current();
      if (signature.length != 64) throw StateError('verification_pending');
      body.addAll(unsigned);
      if (accept != null) body['accept'] = accept;
      if (visible != null) body['public'] = visible;
      body['signature'] = _token(signature);
    }
    final grant = await authorize(action);
    if (_closed) {
      for (final bytes in [grant.request, grant.response, grant.ticket]) {
        bytes.fillRange(0, bytes.length, 0);
      }
      _current();
    }
    final result = await exchangeWitness(
      body,
      grant,
      issuer,
      httpClient,
      clock: clock,
    );
    _current();
    if (result['error'] != null) throw StateError(result['error'] as String);
    if (result['version'] is! int ||
        (result['credential'] != null &&
            result['credential']['subject'] != did)) {
      throw StateError('verification_pending');
    }
    return result;
  }

  Future<WitnessResult> me() => _invoke('me');
  Future<WitnessResult> apply({required bool accept}) =>
      _invoke('apply', accept: accept);
  Future<WitnessResult> challenge(String application, int version) =>
      _invoke('challenge', target: application, version: version);
  Future<WitnessResult> scan(String token) => _invoke('scan', target: token);
  Future<WitnessResult> confirm(
    String token,
    String code,
    int version, {
    required bool accept,
  }) => _invoke(
    'confirm',
    target: token,
    code: code,
    version: version,
    accept: accept,
  );
  Future<WitnessResult> cancel(String application, int version) =>
      _invoke('cancel', target: application, version: version);
  Future<WitnessResult> withdraw(String receipt) =>
      _invoke('withdraw', target: receipt);
  Future<WitnessResult> visibility(int version, bool visible) =>
      _invoke('visibility', version: version, visible: visible);
  Future<WitnessResult> revoke(int version) =>
      _invoke('revoke', version: version);
  Future<WitnessResult> lost(int version) => _invoke('lost', version: version);
  Future<WitnessResult> transfer(
    String target,
    int version, {
    required bool accept,
  }) => _invoke('transfer', target: target, version: version, accept: accept);
}
