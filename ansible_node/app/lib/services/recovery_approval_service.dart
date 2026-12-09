import 'dart:convert';

import 'package:ansible_store/ansible_store.dart';
import 'package:ansible_did/ansible_did.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'identity_anchor_service.dart';
import 'canonical_identity_store.dart';
import 'relay_anchor_client.dart';
import 'secure_device_key_store.dart';

/// Multi-device QR approve-from-other-device (recovery design flow 3a):
/// a NEW device with no backup generates a fresh identity key and a
/// `recovery` re-anchor; an OLD enrolled device scans the request as a QR,
/// the user confirms, and the old device's active IDENTITY key signs the
/// `recovery_proof` and submits — the relay then holds the re-anchor in its
/// 72h grace window (hijack resistance still applies; other enrolled
/// devices are alerted and can veto).
///
/// The QR carries the fully-signed anchor object (the same map
/// `POST /api/v1/identity/anchor` takes, minus `recovery_proof`) so the
/// approving device signs exactly the canonical body the relay will verify.
class RecoveryApprovalService {
  RecoveryApprovalService({
    required this.relayClient,
    DeviceKeyStore? deviceKeyStore,
    IdentityKey? approvalIdentityKey,
    IdentityKey? replacementIdentityKey,
    CanonicalIdentityStore? identityStore,
    FlutterSecureStorage? signerStorage,
    Future<String?> Function()? localHardwarePublicKey,
    DateTime Function()? now,
  }) : deviceKeyStore = deviceKeyStore ?? const SecureDeviceKeyStore(),
       approvalIdentityKey = approvalIdentityKey ?? const ActiveIdentityKey(),
       replacementIdentityKey =
           replacementIdentityKey ?? HardwareBackedIdentityKey(),
       identityStore = identityStore ?? const SecureCanonicalIdentityStore(),
       signerStorage = signerStorage ?? const FlutterSecureStorage(),
       localHardwarePublicKey =
           localHardwarePublicKey ?? _loadHardwarePublicKey,
       now = now ?? (() => DateTime.now().toUtc());

  final RelayAnchorClient relayClient;
  final DeviceKeyStore deviceKeyStore;
  final IdentityKey approvalIdentityKey;
  final IdentityKey replacementIdentityKey;
  final CanonicalIdentityStore identityStore;
  final FlutterSecureStorage signerStorage;
  final Future<String?> Function() localHardwarePublicKey;
  final DateTime Function() now;

  static const qrType = 'elix.recovery.approve';
  static const qrVersion = 1;
  static const _stagedRotationKey = 'elix_staged_identity_rotation_v1';

  static Future<String?> _loadHardwarePublicKey() async =>
      (await HardwareIdentityKey().load())?.publicKeyHex;

  Future<void> stageRotation(RecoveryApprovalRequest request) async {
    if (request.anchor.reason != AnchorReason.rotation) {
      throw ArgumentError('Only rotations may be staged here.');
    }
    await signerStorage.write(
      key: _stagedRotationKey,
      value: jsonEncode({
        'anchor': request.anchor.toCanonicalMap(),
        'device_id': request.deviceKey.deviceId,
        'device_public_key': request.deviceKey.publicKeyHex,
        'device_private_key': request.deviceKey.privateKeyHex,
      }),
    );
  }

  Future<RecoveryApprovalRequest?> loadStagedRotation() async {
    final encoded = await signerStorage.read(key: _stagedRotationKey);
    if (encoded == null) return null;
    final data = (jsonDecode(encoded) as Map).cast<String, dynamic>();
    final anchor = IdentityAnchor.fromMap(
      (data['anchor'] as Map).cast<String, dynamic>(),
    );
    if (anchor.reason != AnchorReason.rotation ||
        await localHardwarePublicKey() != anchor.identityKey) {
      throw const RecoveryApprovalException('staged_key_unavailable');
    }
    final device = DeviceKey.fromStored(
      deviceId: data['device_id'] as String,
      publicKeyHex: data['device_public_key'] as String,
      privateKeyHex: data['device_private_key'] as String,
    );
    if (await Ed25519Keys.publicKeyHexFromSeed(device.privateKeyHex) !=
            device.publicKeyHex ||
        !anchor.devices.any(
          (d) =>
              d.deviceId == device.deviceId &&
              d.deviceKey == device.publicKeyHex,
        )) {
      throw const RecoveryApprovalException('staged_device_key_invalid');
    }
    return RecoveryApprovalRequest(anchor: anchor, deviceKey: device);
  }

  // ── New device side ────────────────────────────────────────────────────────

  /// Builds the recovery request for [did]/[handle] (resolved by the caller):
  /// fresh identity key + fresh device key, a `recovery` anchor chained onto
  /// the relay's active anchor and signed by the new identity key. Returns
  /// null when the DID has no active anchor on the relay.
  ///
  /// The replacement identity key is generated in platform hardware. Only its
  /// public key and signatures enter this request.
  Future<RecoveryApprovalRequest?> buildRequest({
    required String did,
    required String handle,
    AnchorReason reason = AnchorReason.recovery,
  }) async {
    if (reason != AnchorReason.recovery && reason != AnchorReason.rotation) {
      throw ArgumentError.value(reason, 'reason');
    }
    if (reason == AnchorReason.rotation &&
        !await relayClient.supportsSafePendingRotation()) {
      throw const RecoveryApprovalException('relay_rotation_not_supported');
    }
    final previous = await relayClient.fetchActiveAnchor(did);
    if (previous == null) return null;

    final identityKey = replacementIdentityKey;
    final identityKeyHex = await identityKey.publicKeyHex();
    final identityAlgorithm = await identityKey.algorithm();
    final identityCustody = await identityKey.custodyClass();
    final enrolledAt = now();

    final deviceKey = await DeviceKey.generate();
    final attestationSig = await identityKey.sign(
      deviceKey.deviceAttestationMessage(
        custodyClass: CustodyClass.software,
        enrolledAt: enrolledAt,
      ),
    );
    final deviceRecord = deviceKey.toDeviceRecord(
      custodyClass: CustodyClass.software,
      enrolledAt: enrolledAt,
      attestationSigHex: attestationSig,
    );

    // Preserve surviving approved devices. Their public records are
    // re-attested by the replacement hardware identity key, so the promoted
    // anchor adds this device instead of silently removing every old device.
    final approvedDevices = <AnchorDeviceRecord>[];
    for (final existing in previous.devices) {
      final message = DeviceKey.attestationMessageFor(
        deviceId: existing.deviceId,
        deviceKeyHex: existing.deviceKey,
        custodyClass: existing.custodyClass,
        enrolledAt: existing.enrolledAt,
      );
      approvedDevices.add(
        AnchorDeviceRecord(
          deviceId: existing.deviceId,
          deviceKey: existing.deviceKey,
          custodyClass: existing.custodyClass,
          enrolledAt: existing.enrolledAt,
          attestationSig: await identityKey.sign(message),
        ),
      );
    }
    approvedDevices.add(deviceRecord);

    final unsigned = IdentityAnchor(
      schemaVersion: previous.schemaVersion,
      did: did,
      handle: handle,
      identityKey: identityKeyHex,
      // The identity key changes, so the did:key alias is rebuilt for the
      // new key (unlike flow 1, which reinstates the same key).
      alsoKnownAs: identityAlgorithm == 'ed25519'
          ? buildAlsoKnownAs(handle: handle, identityKeyHex: identityKeyHex)
          : ['at://$handle'],
      identityKeyAlgorithm: identityAlgorithm,
      genesisCommitment: previous.genesisCommitment,
      custodyClass: identityCustody,
      devices: approvedDevices,
      prevAnchorCid: previous.computeCid(),
      reason: reason,
      createdAt: enrolledAt,
      sig: '',
    );
    final sig = await identityKey.sign(
      utf8.encode(unsigned.canonicalBodyJson()),
    );
    final anchor = IdentityAnchor(
      schemaVersion: unsigned.schemaVersion,
      did: did,
      handle: handle,
      identityKey: identityKeyHex,
      identityKeyAlgorithm: identityAlgorithm,
      genesisCommitment: unsigned.genesisCommitment,
      alsoKnownAs: unsigned.alsoKnownAs,
      custodyClass: identityCustody,
      devices: approvedDevices,
      prevAnchorCid: unsigned.prevAnchorCid,
      reason: unsigned.reason,
      createdAt: enrolledAt,
      sig: sig,
    );

    return RecoveryApprovalRequest(anchor: anchor, deviceKey: deviceKey);
  }

  /// Installs only public identity metadata plus the new local device key after
  /// Relay accepts the request as pending. No identity private bytes exist to
  /// export or persist in hardware mode.
  Future<void> installApprovedRequest(RecoveryApprovalRequest request) async {
    await identityStore.save(
      CanonicalIdentity(
        did: request.anchor.did,
        handle: request.anchor.handle,
        publicKeyHex: request.anchor.identityKey,
        signingAlgorithm: request.anchor.identityKeyAlgorithm,
        custody: request.anchor.custodyClass == CustodyClass.hardware
            ? 'hardware'
            : 'reduced_trust',
        genesisCommitment: request.anchor.genesisCommitment,
      ),
    );
    await deviceKeyStore.save(request.deviceKey);
    await signerStorage.write(
      key: 'ansible_identity_signing_algorithm',
      value: request.anchor.identityKeyAlgorithm,
    );
    await signerStorage.write(
      key: 'ansible_identity_custody',
      value: request.anchor.custodyClass == CustodyClass.hardware
          ? 'hardware'
          : 'reduced_trust',
    );
    await signerStorage.write(
      key: 'ansible_passkeys_did',
      value: request.anchor.did,
    );
    await signerStorage.write(
      key: 'ansible_passkeys_handle',
      value: request.anchor.handle,
    );
    await signerStorage.write(
      key: 'ansible_passkeys_public_key',
      value: request.anchor.identityKey,
    );
    if (request.anchor.reason == AnchorReason.rotation) {
      await signerStorage.delete(key: _stagedRotationKey);
    }
  }

  /// True once the request's anchor is pending on the relay (the old device
  /// submitted it) — poll from the QR screen.
  Future<PendingAnchor?> pendingFor(String did) {
    return relayClient.fetchPendingAnchor(did);
  }

  Future<bool> isRotationActive(RecoveryApprovalRequest request) async {
    final active = await relayClient.fetchActiveAnchor(request.anchor.did);
    return active != null && active.computeCid() == request.anchor.computeCid();
  }

  // ── Old (approving) device side ────────────────────────────────────────────

  /// Parses a scanned QR payload into the anchor awaiting approval. Returns
  /// null when the payload is not a recovery-approval QR.
  static IdentityAnchor? parseRequest(String qrPayload) {
    try {
      final decoded = jsonDecode(qrPayload);
      if (decoded is! Map ||
          decoded['t'] != qrType ||
          decoded['v'] != qrVersion) {
        return null;
      }
      final anchorMap = decoded['anchor'];
      if (anchorMap is! Map) return null;
      final anchor = IdentityAnchor.fromMap(anchorMap.cast<String, Object?>());
      if (anchor.reason != AnchorReason.recovery &&
          anchor.reason != AnchorReason.rotation) {
        return null;
      }
      return anchor;
    } catch (_) {
      return null;
    }
  }

  /// Approves [anchor] as the enrolled device for [localDid]: verifies it is
  /// a recovery of OUR identity chained onto the CURRENT active anchor,
  /// signs the canonical body with the currently active identity key, and
  /// submits. In hardware-custody mode this requires platform user presence
  /// (Face ID, Touch ID, or the device passcode).
  /// Returns the relay's pending result (grace window).
  ///
  /// Throws [RecoveryApprovalException] on every refusal so the UI can say
  /// exactly why nothing was submitted.
  Future<AnchorSubmitResult> approve({
    required String localDid,
    required IdentityAnchor anchor,
  }) async {
    if (anchor.did != localDid) {
      throw const RecoveryApprovalException('different_identity');
    }
    final active = await relayClient.fetchActiveAnchor(localDid);
    if (active == null) {
      throw const RecoveryApprovalException('no_active_anchor');
    }
    if (anchor.prevAnchorCid != active.computeCid()) {
      // Stale or replayed request — it must chain onto the CURRENT anchor.
      throw const RecoveryApprovalException('stale_request');
    }
    if (anchor.reason == AnchorReason.rotation) {
      if (!await relayClient.supportsSafePendingRotation()) {
        throw const RecoveryApprovalException('relay_rotation_not_supported');
      }
      if (await approvalIdentityKey.publicKeyHex() != active.identityKey) {
        throw const RecoveryApprovalException('different_identity_key');
      }
      final signature = await approvalIdentityKey.sign(
        utf8.encode(anchor.canonicalBodyJson()),
      );
      final signed = IdentityAnchor.fromMap({
        ...anchor.toCanonicalMap(),
        'device_sig': signature,
      });
      final result = await relayClient.submitAnchor(signed, safeRotation: true);
      if (result.state != AnchorState.active ||
          result.anchorCid != anchor.computeCid()) {
        throw const RecoveryApprovalException('rotation_not_active');
      }
      return result;
    }
    if (anchor.reason != AnchorReason.recovery) {
      throw const RecoveryApprovalException('invalid_request');
    }
    final recoveryProof = await approvalIdentityKey.sign(
      utf8.encode(anchor.canonicalBodyJson()),
    );

    final result = await relayClient.submitAnchor(
      anchor,
      recoveryProof: recoveryProof,
    );
    return result;
  }

  Future<AnchorSubmitResult> approveWithRecoveryCode({
    required RecoveryApprovalRequest request,
    required String recoveryCode,
  }) {
    if (recoveryCode.trim().isEmpty) {
      throw const RecoveryApprovalException('missing_recovery_code');
    }
    return relayClient.submitAnchorWithRecoveryCode(
      request.anchor,
      recoveryCode: recoveryCode,
    );
  }
}

/// The new device's outstanding recovery request.
class RecoveryApprovalRequest {
  final IdentityAnchor anchor;

  final DeviceKey deviceKey;

  /// Legacy test/compatibility seam. Hardware recovery never sets or persists
  /// exportable identity material.
  final String? identitySeedHex;

  const RecoveryApprovalRequest({
    required this.anchor,
    required this.deviceKey,
    this.identitySeedHex,
  });

  /// The QR payload the old device scans: the full signed anchor object.
  String toQrPayload() {
    return jsonEncode({
      'v': RecoveryApprovalService.qrVersion,
      't': RecoveryApprovalService.qrType,
      'anchor': anchor.toCanonicalMap(),
    });
  }

  /// Short fingerprint of the NEW identity key for on-screen comparison
  /// (both devices show it; the user confirms they match).
  String get newKeyFingerprint {
    final hex = anchor.identityKey;
    return hex.length >= 16
        ? '${hex.substring(0, 8)}…${hex.substring(hex.length - 8)}'
        : hex;
  }
}

class RecoveryApprovalException implements Exception {
  final String reason;

  const RecoveryApprovalException(this.reason);

  @override
  String toString() => 'RecoveryApprovalException($reason)';
}
