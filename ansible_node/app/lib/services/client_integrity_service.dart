import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Single-use integrity challenge returned by `POST /api/v1/integrity/challenges`.
class ClientIntegrityChallenge {
  const ClientIntegrityChallenge({
    required this.challengeId,
    required this.nonce,
    required this.platform,
    required this.action,
    this.expiresAt,
  });

  final String challengeId;
  final String nonce;
  final String platform;
  final String action;
  final DateTime? expiresAt;

  factory ClientIntegrityChallenge.fromJson(Map<String, dynamic> json) {
    return ClientIntegrityChallenge(
      challengeId: json['challenge_id'] as String? ?? '',
      nonce: json['nonce'] as String? ?? '',
      platform: json['platform'] as String? ?? '',
      action: json['action'] as String? ?? '',
      expiresAt: json['expires_at'] is String
          ? DateTime.tryParse(json['expires_at'] as String)
          : null,
    );
  }
}

/// Platform-specific P0 client integrity proof attached to session issuance
/// and sensitive Relay actions (`auth_register`, `auth_login`, `create_board`,
/// `bind_phone`, `verify_document`).
class ClientIntegrityProof {
  const ClientIntegrityProof({
    required this.platform,
    this.challengeId,
    this.keyId,
    this.attestationObject,
    this.integrityToken,
    this.recaptchaToken,
  });

  final String platform;
  final String? challengeId;
  final String? keyId;
  final String? attestationObject;
  final String? integrityToken;
  final String? recaptchaToken;

  Map<String, dynamic> toJson() => {
        'platform': platform,
        if (challengeId != null && challengeId!.isNotEmpty)
          'challenge_id': challengeId,
        if (keyId != null && keyId!.isNotEmpty) 'key_id': keyId,
        if (attestationObject != null && attestationObject!.isNotEmpty)
          'attestation_object': attestationObject,
        if (integrityToken != null && integrityToken!.isNotEmpty)
          'integrity_token': integrityToken,
        if (recaptchaToken != null && recaptchaToken!.isNotEmpty)
          'token': recaptchaToken,
      };
}

class ClientIntegrityException implements Exception {
  const ClientIntegrityException({
    required this.reasonCode,
    required this.message,
    this.fallbackHint,
  });

  final String reasonCode;
  final String message;
  final String? fallbackHint;

  @override
  String toString() => 'ClientIntegrityException($reasonCode: $message)';
}

typedef IntegrityChallengeFetcher =
    Future<ClientIntegrityChallenge> Function(String platform, String action);

abstract class ClientIntegrityPlatformAdapter {
  String get platformName;
  Future<bool> isSupported();
  Future<ClientIntegrityProof> attest({
    required ClientIntegrityChallenge challenge,
  });
}

/// Native iOS Apple App Attest / Android Google Play Integrity adapter backed
/// by `MethodChannel('io.trisaura.ansible_node/client_integrity')`.
class NativeClientIntegrityAdapter implements ClientIntegrityPlatformAdapter {
  NativeClientIntegrityAdapter({
    MethodChannel? channel,
    String? platformOverride,
  }) : _channel = channel ?? const MethodChannel(channelName),
       _platformOverride = platformOverride;

  static const channelName = 'io.trisaura.ansible_node/client_integrity';

  final MethodChannel _channel;
  final String? _platformOverride;

  @override
  String get platformName {
    if (_platformOverride != null) return _platformOverride;
    if (kIsWeb) return 'web_recaptcha';
    if (Platform.isIOS) return 'ios_app_attest';
    if (Platform.isAndroid) return 'android_play_integrity';
    return 'unsupported';
  }

  @override
  Future<bool> isSupported() async {
    if (platformName != 'ios_app_attest' &&
        platformName != 'android_play_integrity') {
      return false;
    }
    try {
      final supported = await _channel.invokeMethod<bool>('isSupported');
      return supported ?? false;
    } on PlatformException catch (error) {
      // Surface the native reason instead of reporting "unsupported".
      throw ClientIntegrityException(
        reasonCode: error.code.isEmpty
            ? 'client_integrity_platform_error'
            : error.code,
        message:
            error.message ?? 'Native client integrity support check failed.',
      );
    } on MissingPluginException {
      throw const ClientIntegrityException(
        reasonCode: 'client_integrity_plugin_unavailable',
        message: 'Native client integrity channel is unavailable.',
      );
    }
  }

  @override
  Future<ClientIntegrityProof> attest({
    required ClientIntegrityChallenge challenge,
  }) async {
    try {
      if (platformName == 'ios_app_attest') {
        final raw = await _channel.invokeMapMethod<String, dynamic>(
          'attestKey',
          {'challenge_nonce': challenge.nonce},
        );
        final keyId = raw?['key_id'] as String?;
        final attestation = raw?['attestation_object'] as String?;
        if (keyId == null ||
            keyId.isEmpty ||
            attestation == null ||
            attestation.isEmpty) {
          throw const ClientIntegrityException(
            reasonCode: 'app_attest_empty_response',
            message: 'iOS App Attest did not return a key attestation.',
            fallbackHint: 'web_recaptcha_available',
          );
        }
        return ClientIntegrityProof(
          platform: 'ios_app_attest',
          challengeId: challenge.challengeId,
          keyId: keyId,
          attestationObject: attestation,
        );
      }

      if (platformName == 'android_play_integrity') {
        final raw = await _channel.invokeMapMethod<String, dynamic>(
          'requestIntegrityToken',
          {'nonce': challenge.nonce},
        );
        final token = raw?['integrity_token'] as String?;
        if (token == null || token.isEmpty) {
          throw const ClientIntegrityException(
            reasonCode: 'play_integrity_empty_response',
            message: 'Google Play Integrity did not return a token.',
            fallbackHint: 'web_recaptcha_available',
          );
        }
        return ClientIntegrityProof(
          platform: 'android_play_integrity',
          challengeId: challenge.challengeId,
          integrityToken: token,
        );
      }

      throw ClientIntegrityException(
        reasonCode: 'unsupported_integrity_platform',
        message: 'Hardware client integrity is not available on $platformName.',
        fallbackHint: 'web_recaptcha_available',
      );
    } on PlatformException catch (error) {
      throw ClientIntegrityException(
        reasonCode: error.code.isEmpty
            ? 'client_integrity_platform_error'
            : error.code,
        message: error.message ?? 'Native client integrity attestation failed.',
        fallbackHint: 'web_recaptcha_available',
      );
    } on MissingPluginException {
      throw const ClientIntegrityException(
        reasonCode: 'client_integrity_plugin_unavailable',
        message: 'Native client integrity channel is unavailable.',
        fallbackHint: 'web_recaptcha_available',
      );
    }
  }
}

/// High-level P0 Client Integrity coordinator for Flutter Thin Clients.
class ClientIntegrityService {
  ClientIntegrityService({ClientIntegrityPlatformAdapter? adapter})
      : _adapter = adapter ?? NativeClientIntegrityAdapter();

  final ClientIntegrityPlatformAdapter _adapter;

  String get platformName => _adapter.platformName;

  Future<bool> isSupported() => _adapter.isSupported();

  Future<ClientIntegrityProof> obtainProof({
    required String action,
    required IntegrityChallengeFetcher fetchChallenge,
  }) async {
    final supported = await _adapter.isSupported();
    if (!supported) {
      throw ClientIntegrityException(
        reasonCode: 'client_integrity_unsupported',
        message:
            'Hardware integrity attestation (${_adapter.platformName}) is not available on this device.',
        fallbackHint: 'web_recaptcha_available',
      );
    }

    final challenge = await fetchChallenge(_adapter.platformName, action);
    return _adapter.attest(challenge: challenge);
  }
}
