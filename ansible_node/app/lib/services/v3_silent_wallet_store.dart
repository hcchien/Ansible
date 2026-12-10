import 'dart:convert';

import 'v3_session_store.dart';

/// Under-the-hood Silent Self-Custody Wallet for Ansible / Elix V3.1
/// (Constitution V2.1 Base Rule 3 & Base Rule 5).
///
/// Design invariants:
///   * Completely invisible during everyday reading, posting, and verification UX.
///   * Silently persists minimal-disclosure W3C Verifiable Credentials
///     (`HumanityCredential`, `NationalityCredential`, `AgeOver18Credential`)
///     issued by the isolated Verification Service on Lv.2 Passport NFC scans.
///   * Never stores raw passport MRZ, legal names, or document numbers.
///   * Account-scoped credentials survive logout. Export/presentation UX is
///     deferred; everyday requests use server qualifications, never these VCs.
class V3SilentWalletStore {
  V3SilentWalletStore({V3SecureKeyValueStore? storage})
    : _storage = storage ?? const FlutterSecureV3Store();

  String _storageKey(String coreOrigin, String accountDid) {
    if (accountDid.isEmpty) throw ArgumentError('Account DID required');
    return 'elix_v3_wallet_v2_${base64Url.encode(utf8.encode('${Uri.parse(coreOrigin).origin}|$accountDid'))}';
  }

  final V3SecureKeyValueStore _storage;

  Future<List<Map<String, dynamic>>> loadAll({
    required String coreOrigin,
    required String accountDid,
  }) async {
    final raw = await _storage.read(_storageKey(coreOrigin, accountDid));
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .where((vc) => (vc['credentialSubject'] as Map?)?['id'] == accountDid)
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// Merges newly issued minimal-disclosure W3C VCs into secure device storage,
  /// replacing older credentials of the same `id` or credential `type`.
  Future<List<Map<String, dynamic>>> saveCredentials(
    List<Map<String, dynamic>> incoming, {
    required String coreOrigin,
    required String accountDid,
  }) async {
    if (incoming.isEmpty) {
      return loadAll(coreOrigin: coreOrigin, accountDid: accountDid);
    }
    final existing = await loadAll(
      coreOrigin: coreOrigin,
      accountDid: accountDid,
    );
    final merged = <String, Map<String, dynamic>>{};

    for (final vc in existing) {
      merged[_credentialKey(vc)] = vc;
    }
    for (final vc in incoming) {
      if (vc['credentialSubject'] is! Map ||
          vc['credentialSubject']['id'] != accountDid) {
        throw const FormatException(
          'Credential subject does not match this account',
        );
      }
      const claims = {
        'id',
        'humanVerified',
        'humanAssurance',
        'uniquenessAssurance',
        'verificationMethodClass',
        'assuranceLevel',
        'assuranceMethod',
        'jurisdiction',
        'nationality',
        'nationalityVerified',
        'citizenshipVerified',
        'ageOver18',
        'disclosureModel',
      };
      final subject = vc['credentialSubject'] as Map;
      if (subject.keys.any((key) => !claims.contains(key)) ||
          _containsRawIdentity(vc)) {
        throw const FormatException(
          'Raw identity data is not a portable credential',
        );
      }
      merged[_credentialKey(vc)] = Map<String, dynamic>.from(vc);
    }

    final list = merged.values.toList();
    await _storage.write(_storageKey(coreOrigin, accountDid), jsonEncode(list));
    return list;
  }

  // Explicit removal is separate from logout/session expiry.
  Future<void> clear({
    required String coreOrigin,
    required String accountDid,
  }) => _storage.delete(_storageKey(coreOrigin, accountDid));

  bool _containsRawIdentity(Object? value) {
    const prohibited = {
      'passportnumber',
      'documentnumber',
      'nationalid',
      'mrz',
      'birthdate',
      'dateofbirth',
      'phone',
      'phonenumber',
      'legalname',
      'chipdata',
      'privatekey',
      'nullifier',
      'nullifierhash',
    };
    if (value is Map) {
      return value.entries.any(
        (e) =>
            prohibited.contains(
              e.key.toString().toLowerCase().replaceAll('_', ''),
            ) ||
            _containsRawIdentity(e.value),
      );
    }
    return value is List && value.any(_containsRawIdentity);
  }

  String _credentialKey(Map<String, dynamic> vc) {
    final types = vc['type'];
    if (types is List && types.isNotEmpty) {
      final specific = types
          .map((e) => e.toString())
          .where((t) => t != 'VerifiableCredential')
          .join(',');
      if (specific.isNotEmpty) return 'type:$specific';
    }
    final id = vc['id']?.toString();
    if (id != null && id.isNotEmpty) return 'id:$id';
    return 'hash:${jsonEncode(vc).hashCode}';
  }
}
