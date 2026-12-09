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
///   * Accessible only under Account -> Advanced for Credible Exit export or
///     external verifier presentations.
class V3SilentWalletStore {
  V3SilentWalletStore({V3SecureKeyValueStore? storage})
      : _storage = storage ?? const FlutterSecureV3Store();

  static const _storageKey = 'elix_v3_silent_wallet_vcs_v1';
  final V3SecureKeyValueStore _storage;

  Future<List<Map<String, dynamic>>> loadAll() async {
    final raw = await _storage.read(_storageKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// Merges newly issued minimal-disclosure W3C VCs into secure device storage,
  /// replacing older credentials of the same `id` or credential `type`.
  Future<List<Map<String, dynamic>>> saveCredentials(
    List<Map<String, dynamic>> incoming,
  ) async {
    if (incoming.isEmpty) return loadAll();
    final existing = await loadAll();
    final merged = <String, Map<String, dynamic>>{};

    for (final vc in existing) {
      merged[_credentialKey(vc)] = vc;
    }
    for (final vc in incoming) {
      merged[_credentialKey(vc)] = Map<String, dynamic>.from(vc);
    }

    final list = merged.values.toList();
    await _storage.write(_storageKey, jsonEncode(list));
    return list;
  }

  Future<String> exportJson() async {
    final all = await loadAll();
    return const JsonEncoder.withIndent('  ').convert({
      'format': 'elix-silent-wallet-v1',
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      'credentials': all,
    });
  }

  Future<void> clear() async {
    await _storage.delete(_storageKey);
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
