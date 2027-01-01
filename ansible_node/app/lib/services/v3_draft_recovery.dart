import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import 'v3_draft_payload_codec.dart';
import 'v3_drafts_client.dart';

typedef V3RecoveryKeyDerivation = Future<List<int>> Function(
  String normalizedCode,
  List<int> salt,
);

/// Wraps the account DK with a system-generated recovery code.
/// Neither the DK nor the recovery code is sent to the server.
class V3DraftRecoveryCrypto {
  const V3DraftRecoveryCrypto({this.derive});

  final V3RecoveryKeyDerivation? derive;

  static const int memoryKiB = 65536;
  static const int iterations = 3;
  static const int parallelism = 1;

  static Future<List<int>> _deriveInIsolate(Map<String, dynamic> args) async {
    final kdf = Argon2id(
      parallelism: parallelism,
      memory: memoryKiB,
      iterations: iterations,
      hashLength: 32,
    );
    final key = await kdf.deriveKey(
      secretKey: SecretKey(utf8.encode(args['code'] as String)),
      nonce: (args['salt'] as List).cast<int>(),
    );
    return key.extractBytes();
  }

  Future<SecretKey> _kek(String code, List<int> salt) async {
    final normalized = V3DraftKeyStore.normalizeRecoveryCode(code);
    final custom = derive;
    final bytes = custom != null
        ? await custom(normalized, salt)
        : await compute(_deriveInIsolate, <String, dynamic>{
            'code': normalized,
            'salt': salt,
          });
    return SecretKey(bytes);
  }

  static String _enc(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');
  static List<int> _dec(String value) =>
      base64Url.decode(base64Url.normalize(value));

  static List<int> _aad(String did, String keyId) =>
      utf8.encode(jsonEncode(['elix:draft-key-recovery:v1', did, keyId]));

  Future<({String envelopeId, Map<String, dynamic> body})> wrap({
    required String did,
    required V3DraftKeyMaterial key,
    required String recoveryCode,
    required V3DraftKeyState server,
  }) async {
    final random = Random.secure();
    final salt = List<int>.generate(16, (_) => random.nextInt(256));
    final nonce = List<int>.generate(12, (_) => random.nextInt(256));
    final kek = await _kek(recoveryCode, salt);
    final box = await AesGcm.with256bits().encrypt(
      key.keyBytes,
      secretKey: kek,
      nonce: nonce,
      aad: _aad(did, key.keyId),
    );
    return (
      envelopeId: const Uuid().v4().toLowerCase(),
      body: <String, dynamic>{
        'expected_author_did': did,
        'expected_generation': server.generation,
        'key_id': key.keyId,
        'method': 'recovery_code',
        'kdf': 'argon2id',
        'kdf_params': {
          'version': 19,
          'm': memoryKiB,
          't': iterations,
          'p': parallelism,
        },
        'salt': _enc(salt),
        'wrap_alg': 'A256GCM',
        'nonce': _enc(nonce),
        'wrapped_key': _enc([...box.cipherText, ...box.mac.bytes]),
        'envelope_version': 1,
      },
    );
  }

  Future<V3DraftKeyMaterial> unwrap({
    required String did,
    required V3DraftKeyState server,
    required String recoveryCode,
  }) async {
    final envelope = server.envelopes
        .where(
          (e) =>
              e.method == 'recovery_code' &&
              e.keyId == server.keyId &&
              e.envelopeVersion == 1,
        )
        .firstOrNull;
    if (envelope == null ||
        envelope.kdf != 'argon2id' ||
        envelope.wrapAlg != 'A256GCM' ||
        envelope.salt == null) {
      throw StateError('draft_recovery_unavailable');
    }
    final p = envelope.kdfParams ?? const <String, dynamic>{};
    if (p['version'] != 19 ||
        p['m'] != memoryKiB ||
        p['t'] != iterations ||
        p['p'] != parallelism) {
      throw StateError('draft_recovery_unsupported');
    }
    final salt = _dec(envelope.salt!);
    final nonce = _dec(envelope.nonce);
    final wrapped = _dec(envelope.wrappedKey);
    if (salt.length != 16 || nonce.length != 12 || wrapped.length != 48) {
      throw StateError('draft_recovery_unsupported');
    }
    final kek = await _kek(recoveryCode, salt);
    final clear = await AesGcm.with256bits().decrypt(
      SecretBox(
        wrapped.sublist(0, 32),
        nonce: nonce,
        mac: Mac(wrapped.sublist(32)),
      ),
      secretKey: kek,
      aad: _aad(did, envelope.keyId),
    );
    return V3DraftKeyMaterial(
      keyId: envelope.keyId,
      generation: server.generation,
      keyBytes: Uint8List.fromList(clear),
    );
  }
}

enum V3DraftRecoveryStatus { unknown, configured, missing, locked }
