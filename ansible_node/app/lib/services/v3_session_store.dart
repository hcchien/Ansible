import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// V3 progressive trust tiers matching Relay `trust_tier` (0 / 1 / 2) and
/// Constitution V2.0 Base Rule 5.
enum V3TrustTier {
  lv0Guest(0, 'basic'),
  lv1SmsHuman(1, 'sms_verified'),
  lv2StrongHuman(2, 'verified_human');

  const V3TrustTier(this.level, this.reputationTier);

  final int level;
  final String reputationTier;

  static V3TrustTier fromLevel(int? level) {
    switch (level) {
      case 2:
        return V3TrustTier.lv2StrongHuman;
      case 1:
        return V3TrustTier.lv1SmsHuman;
      default:
        return V3TrustTier.lv0Guest;
    }
  }

  static V3TrustTier fromReputationTier(String? tier) {
    switch (tier) {
      case 'verified_human':
      case 'unique_human':
        return V3TrustTier.lv2StrongHuman;
      case 'sms_verified':
      case 'humanity_limited':
        return V3TrustTier.lv1SmsHuman;
      default:
        return V3TrustTier.lv0Guest;
    }
  }

  String label({bool zh = true}) {
    switch (this) {
      case V3TrustTier.lv0Guest:
        return zh ? 'Lv.0 基本帳號' : 'Lv.0 Basic account';
      case V3TrustTier.lv1SmsHuman:
        return zh ? 'Lv.1 帳號驗證' : 'Lv.1 Account check';
      case V3TrustTier.lv2StrongHuman:
        return zh ? 'Lv.2 證件驗證' : 'Lv.2 ID check';
    }
  }

  bool meets(int requiredLevel) => level >= requiredLevel;
}

/// Lightweight account summary cached only alongside the session token.
/// Never stores raw PII, private keys, or business data.
class V3AccountState {
  const V3AccountState({
    required this.did,
    required this.handle,
    required this.custodyClass,
    required this.trustTier,
    this.verifiedAttributes = const [],
    this.reputationTier = 'basic',
    this.exported = false,
    this.trustTierKnown = true,
    this.verifiedAttributesKnown = false,
  });

  final String did;
  final String handle;
  final String custodyClass;
  final V3TrustTier trustTier;
  final List<String> verifiedAttributes;

  /// Whether the server explicitly provided the account's verified attributes.
  final bool verifiedAttributesKnown;
  final String reputationTier;
  final bool exported;

  /// Whether the server explicitly reported a recognized tier for display.
  final bool trustTierKnown;
  V3TrustTier? get displayTrustTier => trustTierKnown ? trustTier : null;

  bool get isHostedCustody => custodyClass == 'hosted_custody';
  bool hasAttribute(String attr) => verifiedAttributes.contains(attr);

  factory V3AccountState.fromJson(Map<String, dynamic> json) {
    final tierInt = json['trust_tier'] is int
        ? json['trust_tier'] as int
        : null;
    final rep = json['reputation_tier'] as String? ?? 'basic';
    final rawAttrs = json['verified_attributes'];
    final attrs = rawAttrs is List
        ? rawAttrs.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : const <String>[];
    return V3AccountState(
      did: json['did'] as String? ?? '',
      handle: json['handle'] as String? ?? '',
      custodyClass: json['custody_class'] as String? ?? 'hosted_custody',
      trustTier: tierInt != null
          ? V3TrustTier.fromLevel(tierInt)
          : V3TrustTier.fromReputationTier(rep),
      verifiedAttributes: attrs,
      verifiedAttributesKnown:
          rawAttrs is List && json['verified_attributes_known'] != false,
      reputationTier: rep,
      exported: json['exported'] as bool? ?? false,
      trustTierKnown:
          json['trust_tier_known'] != false &&
          (json['trust_tier'] != null
              ? const [0, 1, 2].contains(json['trust_tier'])
              : const [
                  'basic',
                  'sms_verified',
                  'humanity_limited',
                  'verified_human',
                  'unique_human',
                ].contains(json['reputation_tier'])),
    );
  }

  Map<String, dynamic> toJson() => {
    'did': did,
    'handle': handle,
    'custody_class': custodyClass,
    'trust_tier': trustTier.level,
    'verified_attributes': verifiedAttributes,
    'verified_attributes_known': verifiedAttributesKnown,
    'reputation_tier': reputationTier,
    'exported': exported,
    if (!trustTierKnown) 'trust_tier_known': false,
  };
}

/// Active native V3 Thin-Client session stored in Keychain / Keystore.
class V3SessionState {
  const V3SessionState({
    required this.sessionId,
    required this.sessionToken,
    required this.account,
    this.integrityPlatform = 'unknown',
    this.expiresAt,
  });

  final String sessionId;
  final String sessionToken;
  final V3AccountState account;
  final String integrityPlatform;
  final DateTime? expiresAt;

  bool get isExpired {
    final exp = expiresAt;
    if (exp == null) return false;
    return !DateTime.now().toUtc().isBefore(exp);
  }

  factory V3SessionState.fromJson(Map<String, dynamic> json) {
    return V3SessionState(
      sessionId: json['session_id'] as String? ?? '',
      sessionToken: json['session_token'] as String? ?? '',
      account: V3AccountState.fromJson(
        Map<String, dynamic>.from(json['account'] as Map? ?? const {}),
      ),
      integrityPlatform: json['integrity_platform'] as String? ?? 'unknown',
      expiresAt: json['expires_at'] is String
          ? DateTime.tryParse(json['expires_at'] as String)
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'session_id': sessionId,
    'session_token': sessionToken,
    'account': account.toJson(),
    'integrity_platform': integrityPlatform,
    if (expiresAt != null) 'expires_at': expiresAt!.toUtc().toIso8601String(),
  };
}

abstract class V3SecureKeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class FlutterSecureV3Store implements V3SecureKeyValueStore {
  const FlutterSecureV3Store([this._storage = const FlutterSecureStorage()]);

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class InMemoryV3Store implements V3SecureKeyValueStore {
  final Map<String, String> _values = {};

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async => _values[key] = value;

  @override
  Future<void> delete(String key) async => _values.remove(key);
}

/// Persists the V3 session and account-scoped safety preferences/report outbox
/// in Keychain/Keystore. No local content database; Level 3 credentials use a
/// separate scoped store. Safety preferences survive logout.
class V3SessionStore {
  V3SessionStore({V3SecureKeyValueStore? storage, String? coreOrigin})
    : _storage = storage ?? const FlutterSecureV3Store(),
      _coreOrigin = coreOrigin == null ? null : Uri.parse(coreOrigin).origin;

  String? _coreOrigin;
  String get coreOrigin => _coreOrigin ?? 'https://relay.elix.cool';
  void bindToOrigin(String origin) {
    final normalized = Uri.parse(origin).origin;
    if (_coreOrigin != null && normalized != _coreOrigin) {
      throw ArgumentError('Session store belongs to another Core origin');
    }
    _coreOrigin = normalized;
  }

  // Never adopt an unscoped legacy token into a different server/environment.
  String get _sessionKey =>
      'elix_v3_session_v2_${base64Url.encode(utf8.encode(coreOrigin))}';
  final V3SecureKeyValueStore _storage;

  Future<V3SessionState?> load() async {
    final raw = await _storage.read(_sessionKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final session = V3SessionState.fromJson(
        Map<String, dynamic>.from(decoded),
      );
      if (session.sessionToken.isEmpty ||
          session.account.did.isEmpty ||
          session.isExpired) {
        await clear();
        return null;
      }
      return session;
    } catch (_) {
      await clear();
      return null;
    }
  }

  Future<void> save(V3SessionState session) async {
    await _storage.write(_sessionKey, jsonEncode(session.toJson()));
  }

  Future<Map<String, dynamic>?> loadOAuthPending() async {
    final raw = await _storage.read('${_sessionKey}_oauth');
    if (raw == null) return null;
    try {
      return Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } catch (_) {
      await clearOAuthPending();
      return null;
    }
  }

  Future<void> saveOAuthPending(Map<String, dynamic> value) =>
      _storage.write('${_sessionKey}_oauth', jsonEncode(value));
  Future<void> clearOAuthPending() => _storage.delete('${_sessionKey}_oauth');

  String _safetyKey(String owner) =>
      '${_sessionKey}_safety_${base64Url.encode(utf8.encode(owner))}';
  Future<Map<String, dynamic>?> loadSafety(String owner) async {
    final raw = await _storage.read(_safetyKey(owner));
    if (raw == null) return null;
    // Do not silently discard corrupted blocks or pending reports.
    return Map<String, dynamic>.from(jsonDecode(raw) as Map);
  }

  Future<void> saveSafety(String owner, Map<String, dynamic> data) =>
      _storage.write(_safetyKey(owner), jsonEncode(data));

  Future<void> clear() async {
    await clearOAuthPending();
    await _storage.delete(_sessionKey);
  }
}
