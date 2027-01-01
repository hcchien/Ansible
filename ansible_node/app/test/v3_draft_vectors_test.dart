import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:ansible_node/services/v3_draft_payload_codec.dart';
import 'package:ansible_node/services/v3_draft_recovery.dart';
import 'package:ansible_node/services/v3_drafts_client.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

const _fixture = 'test/fixtures/drafts_v0.3_vectors.json';
const _did = 'did:elix:ztest-vectors';
const _draftId = '11111111-2222-4333-8444-555555555555';
const _keyId = 'dk_aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee';

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

List<int> _unb64(String value) => base64Url.decode(base64Url.normalize(value));

class _FixedRandom implements Random {
  _FixedRandom(this.bytes);
  final List<int> bytes;
  int _index = 0;

  @override
  int nextInt(int max) {
    if (max != 256 || _index >= bytes.length) {
      throw StateError('Unexpected test randomness request');
    }
    return bytes[_index++];
  }

  @override
  bool nextBool() => throw UnsupportedError('nextBool');
  @override
  double nextDouble() => throw UnsupportedError('nextDouble');
}

V3DraftPlaintext _plain(Map<String, dynamic> json) =>
    V3DraftPlaintext.fromJson(json);

Future<Map<String, dynamic>> _generate() async {
  final dk = List<int>.generate(32, (i) => i);
  final nonce = List<int>.generate(12, (i) => 0xa0 + i);
  final store = V3DraftKeyStore();
  final key = V3DraftKeyMaterial(
    keyId: _keyId,
    generation: 1,
    keyBytes: Uint8List.fromList(dk),
  );
  await store.save(_did, key);
  final codec = E2eDraftPayloadCodec(
    keyStore: store,
    nonceGenerator: () => Uint8List.fromList(nonce),
  );

  final inputs = <Map<String, dynamic>>[
    {
      'name': 'post',
      'kind': 'post',
      'plaintext': {
        'post_type': 'thread',
        'board_id': 'hb_general',
        'title': 'A test post',
        'body': 'Hello from the composer.',
        'metadata': {'visibility': 'public', 'poll': false},
        'client_updated_at': '2027-01-01T03:04:05.000Z',
        'device_id': 'device-test-1',
      },
    },
    {
      'name': 'reply',
      'kind': 'reply',
      'plaintext': {
        'post_type': 'note',
        'board_id': 'hb_general',
        'thread_id': '22222222-3333-4444-8555-666666666666',
        'parent_post_id': '33333333-4444-4555-8666-777777777777',
        'title': '',
        'body': 'A reply to a nested post.',
        'metadata': <String, dynamic>{},
        'client_updated_at': '2027-01-01T03:04:05.123456Z',
        'device_id': 'device-test-1',
      },
    },
    {
      'name': 'empty_title',
      'kind': 'post',
      'plaintext': {
        'title': '',
        'body': 'No title',
        'metadata': <String, dynamic>{},
      },
    },
    {
      'name': 'cjk_body',
      'kind': 'post',
      'plaintext': {
        'post_type': 'note',
        'title': '中文標題',
        'body': '端對端加密草稿。日本語の下書き。한국어 초안。🔐',
        'metadata': <String, dynamic>{},
      },
    },
    {
      'name': 'escaping_and_metadata',
      'kind': 'post',
      'plaintext': {
        'title': 'quote " slash / backslash \\',
        'body': 'line1\nline2\t\u0001 é e\u0301',
        'metadata': {
          'z_last_inserted_first': null,
          'a_first': [1, -2, true, 'x'],
          'nested': {'b': 2, 'a': 1},
        },
      },
    },
  ];

  final base = V3DraftPlaintext(title: '', body: '');
  final overhead = utf8.encode(jsonEncode(base.toJson())).length;
  for (final entry in [
    (name: 'bucket_1024_minus_1', length: 1019),
    (name: 'bucket_1024_exact', length: 1020),
    (name: 'bucket_1024_plus_1', length: 1021),
  ]) {
    inputs.add({
      'name': entry.name,
      'kind': 'post',
      'plaintext': {
        'title': '',
        'body': 'a' * (entry.length - overhead),
        'metadata': <String, dynamic>{},
      },
    });
  }

  final cases = <Map<String, dynamic>>[];
  for (final input in inputs) {
    final kind = V3DraftKind.parse(input['kind'] as String);
    final plaintext = _plain(
      Map<String, dynamic>.from(input['plaintext'] as Map),
    );
    final envelope = await codec.encode(
      accountDid: _did,
      draftId: _draftId,
      kind: kind,
      plaintext: plaintext,
    );
    final aad = E2eDraftPayloadCodec.buildAad(
      accountDid: _did,
      draftId: _draftId,
      keyId: _keyId,
      kind: kind,
    );
    final combined = _unb64(envelope.ct);
    final padded = await AesGcm.with256bits().decrypt(
      SecretBox(
        combined.sublist(0, combined.length - 16),
        nonce: nonce,
        mac: Mac(combined.sublist(combined.length - 16)),
      ),
      secretKey: SecretKey(dk),
      aad: aad,
    );
    final raw = E2eDraftPayloadCodec.unpadPlaintext(Uint8List.fromList(padded));
    cases.add({
      'name': input['name'],
      'input': {
        'account_did': _did,
        'draft_id': _draftId,
        'key_id': _keyId,
        'kind': kind.wire,
        'dk_hex': _hex(dk),
        'nonce_hex': _hex(nonce),
        'plaintext': input['plaintext'],
      },
      'plaintext_json_length': raw.length,
      'plaintext_json_hex': _hex(raw),
      'padded_length': padded.length,
      'padded_hex': _hex(padded),
      'aad_hex': _hex(aad),
      'ciphertext_and_tag_base64': base64.encode(combined),
      'ciphertext_and_tag_base64url': envelope.ct,
      'envelope': envelope.toJson(),
    });
  }

  final salt = List<int>.generate(16, (i) => 0x10 + i);
  final recoveryNonce = List<int>.generate(12, (i) => 0x40 + i);
  const code = '01234-56789-abcde-fghij-klmno-p';
  final random = _FixedRandom([...salt, ...recoveryNonce]);
  final crypto = V3DraftRecoveryCrypto(randomForTesting: random);
  final wrapped = await crypto.wrap(
    did: _did,
    key: key,
    recoveryCode: code,
    server: const V3DraftKeyState(generation: 0),
  );
  final normalized = V3DraftKeyStore.normalizeRecoveryCode(code);
  final derived = await Argon2id(
    parallelism: 1,
    memory: 65536,
    iterations: 3,
    hashLength: 32,
  ).deriveKey(secretKey: SecretKey(utf8.encode(normalized)), nonce: salt);
  final aad = utf8.encode(
    jsonEncode(['elix:draft-key-recovery:v1', _did, _keyId]),
  );
  final recoveryEnvelope = <String, dynamic>{
    'envelope_id': '44444444-5555-4666-8777-888888888888',
    'generation': 1,
    'key_id': wrapped.body['key_id'],
    'method': wrapped.body['method'],
    'kdf': wrapped.body['kdf'],
    'kdf_params': wrapped.body['kdf_params'],
    'salt': wrapped.body['salt'],
    'wrap_alg': wrapped.body['wrap_alg'],
    'nonce': wrapped.body['nonce'],
    'wrapped_key': wrapped.body['wrapped_key'],
    'envelope_version': wrapped.body['envelope_version'],
  };
  final request = <String, dynamic>{...wrapped.body};
  final wrappedBytes = _unb64(wrapped.body['wrapped_key'] as String);

  return {
    'format': 'elix-drafts-test-vectors',
    'spec_version': '0.3',
    'warning': 'Public test data only. Never use these keys or reuse nonces in production.',
    'padding_buckets': E2eDraftPayloadCodec.paddingBuckets,
    'cases': cases,
    'recovery': {
      'name': 'recovery_code_argon2id',
      'input': {
        'account_did': _did,
        'key_id': _keyId,
        'dk_hex': _hex(dk),
        'recovery_code': code,
        'salt_hex': _hex(salt),
        'nonce_hex': _hex(recoveryNonce),
      },
      'normalized_recovery_code': normalized,
      'normalized_recovery_code_utf8_hex': _hex(utf8.encode(normalized)),
      'derived_key_hex': _hex(await derived.extractBytes()),
      'plaintext_hex': _hex(dk),
      'aad_hex': _hex(aad),
      'ciphertext_and_tag_base64': base64.encode(wrappedBytes),
      'ciphertext_and_tag_base64url': wrapped.body['wrapped_key'],
      'envelope': recoveryEnvelope,
      'request_body': request,
    },
  };
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('Dart draft encryption matches the shared v0.3 test vectors', () async {
    final actual = await _generate();
    final output = Platform.environment['ELIX_DRAFT_VECTORS_OUTPUT'];
    if (output != null && output.isNotEmpty) {
      await File(output).writeAsString(
        "${const JsonEncoder.withIndent('  ').convert(actual)}\n",
      );
    }
    final file = File(_fixture);
    if (!file.existsSync() && output != null && output.isNotEmpty) {
      await file.create(recursive: true);
      await file.writeAsString(
        "${const JsonEncoder.withIndent('  ').convert(actual)}\n",
      );
    }
    final expected =
        jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    // Compare serialized JSON as well so field insertion order is preserved.
    expect(jsonEncode(actual), jsonEncode(expected));

    final recovery = expected['recovery'] as Map<String, dynamic>;
    final input = recovery['input'] as Map<String, dynamic>;
    final opened = await const V3DraftRecoveryCrypto().unwrap(
      did: input['account_did'] as String,
      recoveryCode: input['recovery_code'] as String,
      server: V3DraftKeyState.fromJson({
        'generation': 1,
        'key_id': input['key_id'],
        'envelopes': [recovery['envelope']],
      }),
    );
    expect(_hex(opened.keyBytes), input['dk_hex']);

    final store = V3DraftKeyStore();
    final cases = expected['cases'] as List;
    final first = (cases.first as Map)['input'] as Map;
    final dkHex = first['dk_hex'] as String;
    await store.save(
      _did,
      V3DraftKeyMaterial(
        keyId: _keyId,
        generation: 1,
        keyBytes: Uint8List.fromList([
          for (var i = 0; i < dkHex.length; i += 2)
            int.parse(dkHex.substring(i, i + 2), radix: 16),
        ]),
      ),
    );
    final codec = E2eDraftPayloadCodec(keyStore: store);
    for (final raw in cases) {
      final c = raw as Map;
      final ci = c['input'] as Map;
      final decoded = await codec.decode(
        accountDid: ci['account_did'] as String,
        draftId: ci['draft_id'] as String,
        kind: V3DraftKind.parse(ci['kind'] as String),
        envelope: V3DraftEnvelope.fromJson(
          Map<String, dynamic>.from(c['envelope'] as Map),
        ),
      );
      expect(
        jsonEncode(decoded.toJson()),
        jsonEncode(
          _plain(Map<String, dynamic>.from(ci['plaintext'] as Map)).toJson(),
        ),
        reason: c['name'] as String,
      );
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
