import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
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
    required this.issuerDid,
    required this.verifyKey,
    required this.httpClient,
    required this.did,
    required this.device,
    required this.authorize,
    required this.sign,
    this.clock,
    this.onClose,
  });
  final Uri issuer;
  final String issuerDid;
  final List<int> verifyKey;
  final http.Client httpClient;
  final String did, device;
  final WitnessAuthorize authorize;
  final WitnessSigner sign;
  final int Function()? clock;
  final void Function()? onClose;
  bool _closed = false;
  void invalidate() {
    if (_closed) return;
    _closed = true;
    onClose?.call();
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
    // Only the isolated protocol fixture exercises legacy enrollment actions.
    const retained = {'me', 'cancel', 'withdraw', 'revoke', 'lost'};
    const flutter = bool.fromEnvironment('dart.library.ui');
    if (!retained.contains(action) && (flutter || issuer.host != '127.0.0.1')) {
      throw StateError('issuance_retired');
    }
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
        !await verifyCommunityCredential(
          result,
          did,
          issuerDid,
          verifyKey,
          _now(),
        )) {
      throw StateError('verification_pending');
    }
    _current();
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

/// Verify an authenticated current response against the independently pinned
/// issuer key. Cached credentials alone never establish current validity.
Future<bool> verifyCommunityCredential(
  WitnessResult state,
  String did,
  String issuer,
  List<int> key,
  int now,
) async {
  if (state['phase'] != 'active') return !state.containsKey('credential');
  final vc = state['credential'];
  if (vc is! Map<String, dynamic> ||
      vc.length != 7 ||
      did.isEmpty ||
      issuer.isEmpty ||
      key.length != 32 ||
      vc['type'] != 'CommunityAttestationCredential' ||
      vc['issuer'] != issuer ||
      vc['subject'] != did ||
      vc['valid_from'] is! int ||
      vc['valid_until'] is! int ||
      vc['valid_from'] > now ||
      vc['valid_until'] <= now ||
      vc['valid_until'] != state['until'] ||
      vc['valid_until'] - vc['valid_from'] != 180 * 86400 ||
      vc['proof'] is! String ||
      vc['status'] is! String ||
      !RegExp(r'^[a-zA-Z0-9_-]{43}$').hasMatch(vc['status']) ||
      !RegExp(r'^[a-zA-Z0-9_-]{86}$').hasMatch(vc['proof'])) {
    return false;
  }
  final doc = {
    for (final k in [
      'type',
      'issuer',
      'subject',
      'valid_from',
      'valid_until',
      'status',
    ])
      k: vc[k],
  };
  try {
    return await Ed25519().verify(
      utf8.encode(jsonEncode(doc)),
      signature: Signature(
        base64Url.decode(base64Url.normalize(vc['proof'])),
        publicKey: SimplePublicKey(key, type: KeyPairType.ed25519),
      ),
    );
  } catch (_) {
    return false;
  }
}
