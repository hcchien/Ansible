import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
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
  const V3DraftRecoveryCrypto({this.derive, this.randomForTesting});

  final V3RecoveryKeyDerivation? derive;

  /// Only for deterministic test vectors. Production uses secure randomness.
  final Random? randomForTesting;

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
    final random = randomForTesting ?? Random.secure();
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

  static bool hasRecoveryEnvelope(V3DraftKeyState server) =>
      server.envelopes.any(
        (e) =>
            e.method == 'recovery_code' &&
            (e.keyId == server.keyId || e.keyId.isEmpty),
      );

  Future<V3DraftKeyMaterial> unwrap({
    required String did,
    required V3DraftKeyState server,
    required String recoveryCode,
  }) async {
    final envelope = server.envelopes
        .where((e) => e.method == 'recovery_code' && e.keyId == server.keyId)
        .firstOrNull;
    if (envelope == null) {
      throw V3DraftRecoveryException(
        hasRecoveryEnvelope(server)
            ? V3DraftUnlockFailure.corrupted
            : V3DraftUnlockFailure.noCode,
      );
    }
    if (envelope.envelopeVersion != 1 ||
        (envelope.kdf != null && envelope.kdf != 'argon2id') ||
        (envelope.wrapAlg.isNotEmpty && envelope.wrapAlg != 'A256GCM')) {
      throw const V3DraftRecoveryException(V3DraftUnlockFailure.unsupported);
    }
    final p = envelope.kdfParams;
    if (envelope.kdf == null ||
        envelope.wrapAlg.isEmpty ||
        envelope.salt == null ||
        p == null ||
        p['version'] == null ||
        p['m'] == null ||
        p['t'] == null ||
        p['p'] == null) {
      throw const V3DraftRecoveryException(V3DraftUnlockFailure.corrupted);
    }
    if (p['version'] != 19 ||
        p['m'] != memoryKiB ||
        p['t'] != iterations ||
        p['p'] != parallelism) {
      throw const V3DraftRecoveryException(V3DraftUnlockFailure.unsupported);
    }
    final List<int> salt;
    final List<int> nonce;
    final List<int> wrapped;
    try {
      salt = _dec(envelope.salt!);
      nonce = _dec(envelope.nonce);
      wrapped = _dec(envelope.wrappedKey);
    } on FormatException {
      throw const V3DraftRecoveryException(V3DraftUnlockFailure.corrupted);
    }
    if (salt.length != 16 || nonce.length != 12 || wrapped.length != 48) {
      throw const V3DraftRecoveryException(V3DraftUnlockFailure.corrupted);
    }
    final normalized = V3DraftKeyStore.normalizeRecoveryCode(recoveryCode);
    if (!RegExp(r'^[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(normalized)) {
      throw const V3DraftRecoveryException(V3DraftUnlockFailure.wrongCode);
    }
    final kek = await _kek(recoveryCode, salt);
    final List<int> clear;
    try {
      clear = await AesGcm.with256bits().decrypt(
        SecretBox(
          wrapped.sublist(0, 32),
          nonce: nonce,
          mac: Mac(wrapped.sublist(32)),
        ),
        secretKey: kek,
        aad: _aad(did, envelope.keyId),
      );
    } on SecretBoxAuthenticationError {
      throw const V3DraftRecoveryException(V3DraftUnlockFailure.wrongCode);
    }
    return V3DraftKeyMaterial(
      keyId: envelope.keyId,
      generation: server.generation,
      keyBytes: Uint8List.fromList(clear),
    );
  }
}

enum V3DraftRecoveryStatus { unknown, configured, missing, locked }

enum V3DraftUnlockFailure {
  wrongCode,
  rateLimited,
  network,
  corrupted,
  unsupported,
  noCode,
  authRequired,
  unknown,
}

class V3DraftRecoveryException implements Exception {
  const V3DraftRecoveryException(this.failure);
  final V3DraftUnlockFailure failure;

  @override
  String toString() => 'V3DraftRecoveryException(${failure.name})';
}

V3DraftUnlockFailure classifyDraftUnlockError(Object error) {
  if (error is V3DraftRecoveryException) return error.failure;
  if (error is V3DraftsException) {
    if (error.isRateLimited) return V3DraftUnlockFailure.rateLimited;
    if (error.isUnauthorized) return V3DraftUnlockFailure.authRequired;
    if (error.isUpgradeRequired) return V3DraftUnlockFailure.unsupported;
    if (error.error == 'invalid_server_response' ||
        error.error == 'invalid_draft_envelope') {
      return V3DraftUnlockFailure.corrupted;
    }
    if (error.statusCode == 0 ||
        error.statusCode == 408 ||
        error.statusCode >= 500) {
      return V3DraftUnlockFailure.network;
    }
    return V3DraftUnlockFailure.unknown;
  }
  if (error is SocketException ||
      error is TimeoutException ||
      error is http.ClientException ||
      error is HandshakeException ||
      error is HttpException) {
    return V3DraftUnlockFailure.network;
  }
  if (error is V3DraftCodecException) {
    return switch (error.code) {
      V3DraftCodecError.unsupportedEnvelope => V3DraftUnlockFailure.unsupported,
      _ => V3DraftUnlockFailure.corrupted,
    };
  }
  if (error is SecretBoxAuthenticationError) {
    return V3DraftUnlockFailure.wrongCode;
  }
  if (error is FormatException || error is TypeError) {
    return V3DraftUnlockFailure.corrupted;
  }
  return V3DraftUnlockFailure.unknown;
}

String draftUnlockFailureCopy(V3DraftUnlockFailure failure) =>
    switch (failure) {
      V3DraftUnlockFailure.wrongCode => 'drafts.unlock.wrongCode',
      V3DraftUnlockFailure.rateLimited => 'drafts.unlock.rateLimited',
      V3DraftUnlockFailure.network => 'drafts.unlock.network',
      V3DraftUnlockFailure.corrupted => 'drafts.unlock.corrupted',
      V3DraftUnlockFailure.unsupported => 'drafts.unlock.unsupported',
      V3DraftUnlockFailure.noCode => 'drafts.unlock.noCode',
      V3DraftUnlockFailure.authRequired => 'drafts.unlock.authRequired',
      V3DraftUnlockFailure.unknown => 'drafts.unlock.failed',
    };
