import 'dart:convert';

import 'package:ansible_store/ansible_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:ansible_node/services/identity_anchor_service.dart';
import 'package:ansible_node/services/recovery_approval_service.dart';
import 'package:ansible_node/services/relay_anchor_client.dart';
import 'package:ansible_node/services/canonical_identity_store.dart';
import 'package:ansible_node/services/authority_witness_client.dart';

/// In-memory device key store for the approving (old) device.
class _MemoryDeviceKeyStore implements DeviceKeyStore {
  DeviceKey? stored;

  _MemoryDeviceKeyStore(this.stored);

  @override
  Future<DeviceKey?> load() async => stored;

  @override
  Future<void> save(DeviceKey key) async => stored = key;

  @override
  Future<void> clear() async => stored = null;
}

class _FailingWitness extends AuthorityWitnessClient {
  @override
  Future<void> checkpointFromRelay({
    required String relayBaseUrl,
    required String did,
    IdentityAnchor? expectedAnchor,
    String? expectedPublicKeyHex,
  }) async => throw StateError('observer unavailable');
}

void main() {
  const handle = 'tris.elix.cool';

  late IdentityAnchor activeAnchor;
  late String did;
  late DeviceKey oldDeviceKey;
  late IdentityKey oldIdentityKey;

  /// Seeds the "previous" world: an active anchor whose enrolled device is
  /// [oldDeviceKey] — exactly what the approving device holds.
  Future<void> seedActiveAnchor() async {
    oldIdentityKey = InMemoryIdentityKey(
      // 64 hex chars = 32-byte Ed25519 seed.
      'cc' * 1 + 'cc' * 31,
    );
    final identityKeyHex = await oldIdentityKey.publicKeyHex();
    did = deriveDidElix(identityKey: identityKeyHex, handle: handle);
    oldDeviceKey = await DeviceKey.generate();
    final enrolledAt = DateTime.utc(2026, 6, 1);
    final attestationSig = await oldIdentityKey.sign(
      oldDeviceKey.deviceAttestationMessage(
        custodyClass: CustodyClass.software,
        enrolledAt: enrolledAt,
      ),
    );
    final record = oldDeviceKey.toDeviceRecord(
      custodyClass: CustodyClass.software,
      enrolledAt: enrolledAt,
      attestationSigHex: attestationSig,
    );
    final unsigned = IdentityAnchor(
      did: did,
      handle: handle,
      identityKey: identityKeyHex,
      alsoKnownAs: buildAlsoKnownAs(
        handle: handle,
        identityKeyHex: identityKeyHex,
      ),
      custodyClass: CustodyClass.software,
      devices: [record],
      prevAnchorCid: null,
      reason: AnchorReason.initial,
      createdAt: enrolledAt,
      sig: '',
    );
    final sig = await oldIdentityKey.sign(
      utf8.encode(unsigned.canonicalBodyJson()),
    );
    activeAnchor = IdentityAnchor.fromMap({
      ...unsigned.toCanonicalMap(),
      'sig': sig,
    });
  }

  MockClient relay({List<Map<String, Object?>>? submissions}) {
    return MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path.contains('/identity/anchor/')) {
        return http.Response(jsonEncode(activeAnchor.toCanonicalMap()), 200);
      }
      if (request.method == 'POST' &&
          request.url.path.endsWith('/identity/anchor')) {
        submissions?.add(
          (jsonDecode(request.body) as Map).cast<String, Object?>(),
        );
        return http.Response(
          jsonEncode({
            'state': 'pending',
            'anchor_cid': 'sha256:pending',
            'grace_until': '2026-07-06T00:00:00Z',
          }),
          202,
        );
      }
      return http.Response('{"error":"unexpected"}', 500);
    });
  }

  RecoveryApprovalService service(MockClient client, {DeviceKey? approverKey}) {
    return RecoveryApprovalService(
      relayClient: RelayAnchorClient(
        baseUrl: 'http://relay.test',
        client: client,
      ),
      deviceKeyStore: _MemoryDeviceKeyStore(approverKey),
      approvalIdentityKey: oldIdentityKey,
      replacementIdentityKey: InMemoryIdentityKey('dd' * 32),
      now: () => DateTime.utc(2026, 7, 3),
    );
  }

  setUp(seedActiveAnchor);

  test(
    'accepted rotation distinguishes pending observer confirmation',
    () async {
      final client = RelayAnchorClient(
        baseUrl: 'http://relay.test',
        authorityWitness: _FailingWitness(),
        client: MockClient((request) async {
          final anchor = IdentityAnchor.fromMap(
            (jsonDecode(request.body) as Map).cast<String, dynamic>(),
          );
          return http.Response(
            jsonEncode({'state': 'active', 'anchor_cid': anchor.computeCid()}),
            200,
          );
        }),
      );
      await expectLater(
        client.submitAnchor(activeAnchor, safeRotation: true),
        throwsArgumentError,
      );
      final rotation = IdentityAnchor.fromMap({
        ...activeAnchor.toCanonicalMap(),
        'reason': 'rotation',
      });
      await expectLater(
        client.submitAnchor(rotation, safeRotation: true),
        throwsA(isA<RotationObserverPendingException>()),
      );
    },
  );

  test('rotation is refused when relay lacks safe pending cleanup', () async {
    final client = MockClient((_) async => http.Response('{}', 404));
    await expectLater(
      service(
        client,
      ).buildRequest(did: did, handle: handle, reason: AnchorReason.rotation),
      throwsA(
        isA<RecoveryApprovalException>().having(
          (e) => e.reason,
          'reason',
          'relay_rotation_not_supported',
        ),
      ),
    );
  });

  test(
    'staged rotation survives reopening and rejects a different hardware key',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final storage = const FlutterSecureStorage();
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/rotation/capabilities')) {
          return http.Response('{"supersedes_pending_recovery":true}', 200);
        }
        return http.Response(jsonEncode(activeAnchor.toCanonicalMap()), 200);
      });
      String? localKey;
      final svc = RecoveryApprovalService(
        relayClient: RelayAnchorClient(
          baseUrl: 'http://relay.test',
          client: client,
        ),
        replacementIdentityKey: InMemoryIdentityKey('dd' * 32),
        signerStorage: storage,
        localHardwarePublicKey: () async => localKey,
      );
      final request = (await svc.buildRequest(
        did: did,
        handle: handle,
        reason: AnchorReason.rotation,
      ))!;
      await svc.stageRotation(request);
      localKey = request.anchor.identityKey;
      final restored = (await svc.loadStagedRotation())!;
      expect(restored.anchor.computeCid(), request.anchor.computeCid());
      expect(restored.deviceKey.deviceId, request.deviceKey.deviceId);
      localKey = 'wrong';
      await expectLater(
        svc.loadStagedRotation(),
        throwsA(isA<RecoveryApprovalException>()),
      );
    },
  );

  test('activating replacement configures the signer and preserves canonical identity', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final identityStore = InMemoryCanonicalIdentityStore();
    final keys = _MemoryDeviceKeyStore(null);
    final storage = const FlutterSecureStorage();
    final svc = RecoveryApprovalService(
      relayClient: RelayAnchorClient(
        baseUrl: 'http://relay.test',
        client: relay(),
      ),
      replacementIdentityKey: InMemoryIdentityKey('dd' * 32),
      identityStore: identityStore,
      deviceKeyStore: keys,
      signerStorage: storage,
    );
    final req = (await svc.buildRequest(did: did, handle: handle))!;
    await svc.installApprovedRequest(req);
    expect((await identityStore.load())!.did, did);
    expect(
      await storage.read(key: 'ansible_identity_signing_algorithm'),
      req.anchor.identityKeyAlgorithm,
    );
    expect(
      await storage.read(key: 'ansible_passkeys_public_key'),
      req.anchor.identityKey,
    );
    expect((await keys.load())!.deviceId, req.deviceKey.deviceId);
  });

  test('immediate rotation is signed by both identity keys', () async {
    Map<String, Object?>? submitted;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/rotation/capabilities')) {
        return http.Response('{"supersedes_pending_recovery":true}', 200);
      }
      if (request.method == 'GET') {
        return http.Response(jsonEncode(activeAnchor.toCanonicalMap()), 200);
      }
      expect(request.url.path, '/api/v1/identity/rotation/safe');
      submitted = (jsonDecode(request.body) as Map).cast<String, Object?>();
      final anchor = IdentityAnchor.fromMap(submitted!);
      return http.Response(
        jsonEncode({'state': 'active', 'anchor_cid': anchor.computeCid()}),
        200,
      );
    });
    final newDevice = service(client);
    final request = (await newDevice.buildRequest(
      did: did,
      handle: handle,
      reason: AnchorReason.rotation,
    ))!;
    final parsed = RecoveryApprovalService.parseRequest(request.toQrPayload())!;
    expect(parsed.reason, AnchorReason.rotation);
    final result = await service(client).approve(localDid: did, anchor: parsed);
    expect(result.state, AnchorState.active);
    final body = utf8.encode(parsed.canonicalBodyJson());
    expect(
      await Ed25519Keys.verify(
        publicKeyHex: parsed.identityKey,
        message: body,
        sigHex: submitted!['sig'] as String,
      ),
      isTrue,
    );
    expect(
      await Ed25519Keys.verify(
        publicKeyHex: activeAnchor.identityKey,
        message: body,
        sigHex: submitted!['device_sig'] as String,
      ),
      isTrue,
    );
  });

  test(
    'full round trip: build → QR → parse → approve submits a valid proof',
    () async {
      final submissions = <Map<String, Object?>>[];
      final client = relay(submissions: submissions);

      // New device builds the request.
      final newDevice = service(client);
      final request = await newDevice.buildRequest(did: did, handle: handle);
      expect(request, isNotNull);
      expect(request!.anchor.reason, AnchorReason.recovery);
      expect(request.anchor.prevAnchorCid, activeAnchor.computeCid());
      expect(request.newKeyFingerprint, contains('…'));

      // QR round trip.
      final parsed = RecoveryApprovalService.parseRequest(
        request.toQrPayload(),
      );
      expect(parsed, isNotNull);
      expect(parsed!.computeCid(), request.anchor.computeCid());

      // Old (enrolled) device approves.
      final oldDevice = service(client, approverKey: oldDeviceKey);
      final result = await oldDevice.approve(localDid: did, anchor: parsed);
      expect(result.isPending, isTrue);
      expect(result.graceUntil, isNotNull);

      // The submission carries the anchor + a recovery_proof that verifies
      // against the active identity key over the canonical body. The device
      // key is enrollment metadata, not the recovery authority.
      expect(submissions, hasLength(1));
      final submitted = submissions.single;
      expect(submitted['did'], did);
      expect(submitted['reason'], 'recovery');
      final proof = submitted['recovery_proof'] as String;
      expect(
        await Ed25519Keys.verify(
          publicKeyHex: activeAnchor.identityKey,
          message: utf8.encode(parsed.canonicalBodyJson()),
          sigHex: proof,
        ),
        isTrue,
      );
    },
  );

  test('refuses a request for someone else\'s identity', () async {
    final client = relay();
    final request = await service(client)
        .buildRequest(did: did, handle: handle);
    final oldDevice = service(client, approverKey: oldDeviceKey);

    await expectLater(
      oldDevice.approve(localDid: 'did:elix:notme', anchor: request!.anchor),
      throwsA(
        isA<RecoveryApprovalException>().having(
          (e) => e.reason,
          'reason',
          'different_identity',
        ),
      ),
    );
  });

  test(
    'refuses a stale request that does not chain onto the active anchor',
    () async {
      final client = relay();
      final request = await service(client)
          .buildRequest(did: did, handle: handle);

      final stale = IdentityAnchor.fromMap({
        ...request!.anchor.toCanonicalMap(),
        'prev_anchor_cid': 'sha256:stale',
      });

      final oldDevice = service(client, approverKey: oldDeviceKey);
      await expectLater(
        oldDevice.approve(localDid: did, anchor: stale),
        throwsA(
          isA<RecoveryApprovalException>().having(
            (e) => e.reason,
            'reason',
            'stale_request',
          ),
        ),
      );
    },
  );

  test(
    'active identity key can approve without an exportable device key',
    () async {
      final submissions = <Map<String, Object?>>[];
      final client = relay(submissions: submissions);
      final request = await service(client)
          .buildRequest(did: did, handle: handle);

      final oldDevice = service(client); // no legacy device private key
      final result = await oldDevice.approve(
        localDid: did,
        anchor: request!.anchor,
      );
      expect(result.isPending, isTrue);
      expect(submissions, hasLength(1));
    },
  );

  test('non-recovery or malformed QR payloads parse to null', () {
    expect(RecoveryApprovalService.parseRequest('not json'), isNull);
    expect(
      RecoveryApprovalService.parseRequest(jsonEncode({'v': 1, 't': 'other'})),
      isNull,
    );
    expect(
      RecoveryApprovalService.parseRequest(
        jsonEncode({'v': 1, 't': RecoveryApprovalService.qrType, 'anchor': 3}),
      ),
      isNull,
    );
  });
}
