import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:ansible_did/ansible_did.dart';
import 'package:ansible_store/ansible_store.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'atproto_client.dart';
import 'op_signature_payload.dart';

/// The reviewer expressly starts a reduced-trust sample identity. Only its
/// public genesis and nonce proof go to the development Relay. The software
/// key lives in the Android process for the lifetime of this demo route.
class DemoRelaySession {
  DemoRelaySession({http.Client? client})
    : _relay = AtProtoClient(
        baseUrl: 'https://relay-dev.elix.cool',
        client: client,
      );

  static const _channel = MethodChannel('elix/demo_identity');
  final AtProtoClient _relay;
  final String _nonce = _randomNonce();
  bool _closed = false;
  bool _opened = false;
  AnchoredDid? _anchored;
  String? _verifiedPublicKey;

  static String _randomNonce() {
    final random = Random.secure();
    return List.generate(
      32,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  void _checkOpen() {
    if (_closed) throw StateError('Demo closed');
  }

  Future<AnchoredDid> connect() async {
    _checkOpen();
    _opened = true;
    final key = await _channel.invokeMethod<String>('open', {
      'session': _nonce,
    });
    if (key == null) throw StateError('Demo key unavailable');
    _checkOpen();
    final did = deriveDidElixV1(genesisKey: key, genesisNonceHex: _nonce);
    final genesis = buildDidElixV1GenesisCommitment(
      genesisKey: key,
      genesisNonceHex: _nonce,
    );
    final suffix = 'sample-${_nonce.substring(0, 20)}';
    if (_anchored == null) {
      final challenge = await _relay.register(
        publicKeyHex: key,
        handleSuffix: suffix,
        did: did,
        signingAlgorithm: 'p256-sha256',
      );
      final handle = challenge.handle;
      if (handle == null ||
          handle.split('.').first != suffix ||
          challenge.nonce.isEmpty) {
        throw const FormatException('Invalid sample registration challenge');
      }
      _checkOpen();
      final proof = didElixV1RegistrationPayload(
        nonce: challenge.nonce,
        did: did,
        genesisCommitment: genesis,
      );
      final sig = await _sign(proof);
      _checkOpen();
      final result = await _relay.anchor(
        AnchorRequest(
          did: did,
          publicKeyHex: key,
          handle: handle,
          registrationSig: sig,
          nonce: challenge.nonce,
          signingAlgorithm: 'p256-sha256',
          genesisCommitment: genesis,
        ),
      );
      if (result.did != did || result.handle != handle) {
        throw const FormatException('Sample identity was not anchored');
      }
      _anchored = result;
    }
    _checkOpen();
    final anchored = _anchored!;
    final registered = await _relay.registeredIdentity(did);
    if (registered == null ||
        registered.handle != anchored.handle ||
        registered.publicKeyHex != key ||
        registered.signingAlgorithm != 'p256-sha256') {
      throw const FormatException('Test Relay identity binding did not match');
    }
    _verifiedPublicKey = key;
    return anchored;
  }

  Future<String> _sign(String payload) async {
    _checkOpen();
    final signature = await _channel.invokeMethod<String>('sign', {
      'session': _nonce,
      'message': Uint8List.fromList(utf8.encode(payload)),
    });
    if (signature == null) throw StateError('Demo signature unavailable');
    return signature;
  }

  Future<void> verifyPost(String title, String body) async {
    final key = _verifiedPublicKey;
    if (key == null) throw StateError('Demo identity has not been verified');
    final id = _randomNonce();
    final payload = OpSignaturePayload.fromFields(
      opId: id,
      authorDid: _anchored!.did,
      entityType: 'thread',
      entityId: id,
      opType: 'insert',
      payload: jsonEncode({'title': title, 'body': body}),
    );
    final signature = await _sign(payload);
    // Public-key verification only. This call never loads an account key.
    if (!await HardwareIdentityKey().verify(
      publicKeyHex: key,
      message: utf8.encode(payload),
      signatureHex: signature,
    )) {
      throw StateError('Invalid sample signature');
    }
  }

  void dispose() {
    _closed = true;
    _relay.close();
    if (_opened) {
      unawaited(_channel.invokeMethod<void>('close', {'session': _nonce}));
    }
  }
}
