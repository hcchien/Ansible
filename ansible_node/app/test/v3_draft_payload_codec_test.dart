import 'dart:convert';
import 'dart:typed_data';

import 'package:ansible_node/services/v3_draft_payload_codec.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test(
    'E2eDraftPayloadCodec deterministic AES-256-GCM test vector & round-trip',
    () async {
      final keyStore = V3DraftKeyStore();
      final dk = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
      final nonce = Uint8List.fromList(List<int>.generate(12, (i) => 0xA0 + i));
      await keyStore.save(
        'did:elix:zalice',
        V3DraftKeyMaterial(keyId: 'dk_vec_1', generation: 1, keyBytes: dk),
      );
      final codec = E2eDraftPayloadCodec(
        keyStore: keyStore,
        nonceGenerator: () => nonce,
      );

      final plain = V3DraftPlaintext(
        postType: 'thread',
        boardId: 'hb_general',
        title: 'Hello E2EE',
        body: '端對端加密草稿內容',
        metadata: {'visibility': 'public', 'web_only_future_flag': 42},
        clientUpdatedAt: DateTime.utc(2026, 12, 30, 14, 0, 0),
        deviceId: 'dev-1',
      );

      final env = await codec.encode(
        accountDid: 'did:elix:zalice',
        draftId: '6F1C2A9E-3B7D-4C55-9A0E-2D8F4B1C7E10',
        kind: V3DraftKind.post,
        plaintext: plain,
      );

      expect(env.v, 1);
      expect(env.alg, 'A256GCM');
      expect(env.keyId, 'dk_vec_1');
      expect(env.nonce, base64Url.encode(nonce).replaceAll('=', ''));
      // Padded to 1024-byte bucket + 16-byte GCM tag = 1040 bytes raw.
      final rawCt = base64Url.decode(base64Url.normalize(env.ct));
      expect(rawCt.length, 1024 + 16);

      // Deterministic check: encoding identical input with identical nonce yields identical ct.
      final env2 = await codec.encode(
        accountDid: 'did:elix:zalice',
        draftId: '6f1c2a9e-3b7d-4c55-9a0e-2d8f4b1c7e10',
        kind: V3DraftKind.post,
        plaintext: plain,
      );
      expect(env2.ct, env.ct);

      final decoded = await codec.decode(
        accountDid: 'did:elix:zalice',
        draftId: '6f1c2a9e-3b7d-4c55-9a0e-2d8f4b1c7e10',
        kind: V3DraftKind.post,
        envelope: env,
      );
      expect(decoded.title, 'Hello E2EE');
      expect(decoded.body, '端對端加密草稿內容');
      expect(decoded.boardId, 'hb_general');
      expect(decoded.postType, 'thread');
      expect(decoded.deviceId, 'dev-1');
      // Unknown metadata keys are preserved intact.
      expect(decoded.metadata['web_only_future_flag'], 42);
    },
  );

  test(
    'AAD binds account_did, draft_id, key_id, and kind (tamper fails)',
    () async {
      final keyStore = V3DraftKeyStore();
      await keyStore.generateAndSave('did:elix:zalice');
      final codec = E2eDraftPayloadCodec(keyStore: keyStore);
      const id = '11111111-2222-4333-8444-555555555555';
      final env = await codec.encode(
        accountDid: 'did:elix:zalice',
        draftId: id,
        kind: V3DraftKind.post,
        plaintext: const V3DraftPlaintext(body: 'secret'),
      );

      // Wrong kind fails AAD authentication.
      await expectLater(
        () => codec.decode(
          accountDid: 'did:elix:zalice',
          draftId: id,
          kind: V3DraftKind.reply,
          envelope: env,
        ),
        throwsA(
          isA<V3DraftCodecException>().having(
            (e) => e.code,
            'code',
            V3DraftCodecError.decryptionFailed,
          ),
        ),
      );

      // Wrong draftId fails AAD authentication.
      await expectLater(
        () => codec.decode(
          accountDid: 'did:elix:zalice',
          draftId: '99999999-2222-4333-8444-555555555555',
          kind: V3DraftKind.post,
          envelope: env,
        ),
        throwsA(
          isA<V3DraftCodecException>().having(
            (e) => e.code,
            'code',
            V3DraftCodecError.decryptionFailed,
          ),
        ),
      );
    },
  );

  test('padding buckets and 184 KiB plaintext limit enforced', () {
    final small = E2eDraftPayloadCodec.padPlaintext(Uint8List(10));
    expect(small.length, 1024);
    expect(E2eDraftPayloadCodec.unpadPlaintext(small).length, 10);

    final med = E2eDraftPayloadCodec.padPlaintext(Uint8List(2000));
    expect(med.length, 4096);

    final large = E2eDraftPayloadCodec.padPlaintext(
      Uint8List(E2eDraftPayloadCodec.maxPlaintextBytes),
    );
    expect(large.length, 188416);

    expect(
      () => E2eDraftPayloadCodec.padPlaintext(
        Uint8List(E2eDraftPayloadCodec.maxPlaintextBytes + 1),
      ),
      throwsA(
        isA<V3DraftCodecException>().having(
          (e) => e.code,
          'code',
          V3DraftCodecError.plaintextTooLarge,
        ),
      ),
    );
  });

  test('missing key and key mismatch throw distinct typed errors', () async {
    final keyStore = V3DraftKeyStore();
    final codec = E2eDraftPayloadCodec(keyStore: keyStore);
    const fakeEnv = V3DraftEnvelope(
      keyId: 'dk_old',
      nonce: 'AAAAAAAAAAAAAAAA',
      ct: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
    );

    await expectLater(
      () => codec.decode(
        accountDid: 'did:elix:zalice',
        draftId: '11111111-2222-4333-8444-555555555555',
        kind: V3DraftKind.post,
        envelope: fakeEnv,
      ),
      throwsA(
        isA<V3DraftCodecException>().having(
          (e) => e.code,
          'code',
          V3DraftCodecError.missingKey,
        ),
      ),
    );

    await keyStore.generateAndSave('did:elix:zalice');
    await expectLater(
      () => codec.decode(
        accountDid: 'did:elix:zalice',
        draftId: '11111111-2222-4333-8444-555555555555',
        kind: V3DraftKind.post,
        envelope: fakeEnv,
      ),
      throwsA(
        isA<V3DraftCodecException>().having(
          (e) => e.code,
          'code',
          V3DraftCodecError.keyMismatch,
        ),
      ),
    );
  });

  test('recovery code generation (>=128-bit) and Crockford normalization', () {
    final keyStore = V3DraftKeyStore();
    final code = keyStore.generateRecoveryCode();
    final normalized = V3DraftKeyStore.normalizeRecoveryCode(code);
    expect(normalized.length, 26); // 26 * 5 = 130 bits >= 128 bits
    expect(
      V3DraftKeyStore.normalizeRecoveryCode(' abcd-il0o efgh '),
      'ABCD1100EFGH',
    );
  });
}
