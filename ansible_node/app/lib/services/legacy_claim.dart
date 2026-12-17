import 'dart:convert';

import 'package:ansible_did/ansible_did.dart';

import 'canonical_identity_store.dart';
import 'v3_thin_client_service.dart';

/// No arbitrary server text is ever sent to the legacy signing key.
class LegacyClaim {
  LegacyClaim(this.service, this.owner, {DidSigner? signer})
    : _signer = signer ?? DidSignerImpl(),
      _current = service.communityAccountGuard();

  final V3ThinClientService service;
  final String owner;
  final DidSigner _signer;
  final bool Function() _current;
  static Future<void>? _bridge;
  static const domain = 'elix.legacy-account-claim.v1';
  bool _closed = false;
  void close() => _closed = true;
  bool get current => !_closed && _current() && service.account?.did == owner;
  void _check() {
    if (!current) throw StateError('account_changed');
  }

  Future<Map<String, dynamic>> preview(CanonicalIdentity source) async {
    _check();
    final challenge = await service.claimRequest(owner, {
      'step': 'start',
      'source_did': source.did,
      'target_did': owner,
    });
    return _sign(source, challenge, 'preview');
  }

  Future<Map<String, dynamic>> confirm(
    CanonicalIdentity source,
    Map<String, dynamic> preview,
  ) => _sign(source, preview, 'apply');

  Future<Map<String, dynamic>> _sign(
    CanonicalIdentity source,
    Map<String, dynamic> data,
    String step,
  ) async {
    _check();
    final nonce = data['nonce'],
        expiry = data['expires_at'],
        snapshot = data['snapshot'];
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (data['step'] != step ||
        data['source_did'] != source.did ||
        data['target_did'] != owner ||
        ![
          source.did,
          owner,
        ].every(RegExp(r'^did:elix:[a-zA-Z0-9]+$').hasMatch) ||
        nonce is! String ||
        !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(nonce) ||
        expiry is! int ||
        expiry <= now ||
        expiry > now + 360 ||
        snapshot is! String ||
        (step == 'preview'
            ? snapshot != '-'
            : !RegExp(r'^[0-9a-f]{64}$').hasMatch(snapshot))) {
      throw StateError('invalid_challenge');
    }
    if (source.signingAlgorithm == 'ed25519' && _signer is DidSignerImpl) {
      await (_bridge ??= initRustBridge());
    }
    _check();
    final bytes = utf8.encode(
      [domain, step, source.did, owner, nonce, expiry, snapshot].join('\n'),
    );
    final signature = await _signer.sign(bytes);
    _check();
    final result = await service.claimRequest(owner, {
      'step': step,
      'source_did': source.did,
      'target_did': owner,
      'nonce': nonce,
      'expires_at': expiry,
      'snapshot': snapshot,
      'signature': signature.hex,
    });
    _check();
    final complete = result['step'] == 'complete';
    if (result['source_did'] != source.did ||
        result['target_did'] != owner ||
        (!complete &&
            (step != 'preview' ||
                result['step'] != 'apply' ||
                ![
                  'publications',
                  'outgoing_follows',
                  'skipped',
                ].every((k) => result[k] is int && result[k] >= 0)))) {
      throw StateError('invalid_receipt');
    }
    return result;
  }
}
