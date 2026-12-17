import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'client_integrity_service.dart';
import 'community_client.dart';
import 'community_grant.dart';

class CommunityIOS {
  static const _channel = MethodChannel(
    NativeClientIntegrityAdapter.channelName,
  );
  static const _origin = String.fromEnvironment('ELIX_CV_ORIGIN');
  static const _did = String.fromEnvironment('ELIX_CV_ISSUER_DID');
  static const _verify = String.fromEnvironment('ELIX_CV_VERIFY_KEY');
  static const _transport = String.fromEnvironment(
    'ELIX_CV_TRANSPORT_PUBLIC_KEY',
  );
  static bool get configured {
    final uri = Uri.tryParse(_origin);
    final key = RegExp(r'^[a-fA-F0-9]{64}$');
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        uri.origin == _origin &&
        RegExp(r'^did:elix:z[a-z2-7]{51}[aq]$').hasMatch(_did) &&
        key.hasMatch(_verify) &&
        key.hasMatch(_transport) &&
        _verify != _transport;
  }

  static Future<CommunityClient> open(
    String did,
    Future<String> Function(String) authorize,
    bool Function() current,
  ) async {
    void check() {
      if (!configured || !current()) throw StateError('session_changed');
    }

    check();
    final key = await _channel.invokeMethod<Uint8List>('communityOpen');
    check();
    if (key == null || key.length != 32) {
      throw StateError('verification_pending');
    }
    final device = base64Url.encode(key).replaceAll('=', '');
    final origin = Uri.parse(_origin);
    final httpClient = http.Client();
    List<int> decode(String hex) => List.generate(
      32,
      (i) => int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16),
    );
    Future<Uint8List> sign(Uint8List msg) async {
      check();
      final value = await _channel.invokeMethod<Uint8List>(
        'communitySign',
        msg,
      );
      check();
      if (value == null) throw StateError('verification_pending');
      return value;
    }

    return CommunityClient(
      issuer: origin,
      issuerDid: _did,
      verifyKey: decode(_verify),
      did: did,
      device: device,
      httpClient: httpClient,
      onClose: httpClient.close,
      sign: sign,
      authorize: (action) => obtainCommunityGrant(
        issuer: origin,
        client: httpClient,
        transportKey: decode(_transport),
        action: action,
        device: device,
        sign: sign,
        authorize: authorize,
        recall: () async {
          check();
          final value = await _channel.invokeMethod<String>('communityRecall');
          if (value == null || value.isEmpty) {
            throw StateError('device_unavailable');
          }
          return value;
        },
      ),
    );
  }
}
