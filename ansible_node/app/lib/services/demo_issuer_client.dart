import 'dart:convert';

import 'package:ansible_vc/ansible_vc.dart';
import 'package:http/http.dart' as http;

import 'wallet_credential_verifier.dart';

/// This client accepts only the development issuer's fixed fictional card.
class DemoIssuerClient {
  DemoIssuerClient({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;

  Future<TrisAuraCredential> fetchMembership() async {
    const issuer = 'did:web:issuer-dev.elix.cool';
    final uri = Uri.https(
      'issuer-dev.elix.cool',
      '/api/v1/demo/sample-membership',
    );
    final response = await _client
        .send(http.Request('GET', uri)..followRedirects = false)
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) throw StateError('Demo issuer unavailable');
    final bytes = <int>[];
    await for (final chunk in response.stream.timeout(
      const Duration(seconds: 15),
    )) {
      bytes.addAll(chunk);
      if (bytes.length > 65536) {
        throw const FormatException('Sample credential too large');
      }
    }
    final card = TrisAuraCredential.fromJson(
      jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>,
    );
    final now = DateTime.now().toUtc();
    if (card.issuerDid != issuer ||
        card.holderDid != 'did:example:community-garden-guest' ||
        card.types.length != 2 ||
        !card.types.contains('VerifiableCredential') ||
        !card.types.contains('DemoMembership') ||
        card.validFrom.isAfter(now) ||
        !now.isBefore(card.validUntil)) {
      throw const FormatException('Unexpected sample credential');
    }
    final verifier = WalletCredentialVerifier(
      trustedIssuers: {issuer},
      client: _client,
    );
    if (!await verifier.verify(card) ||
        await verifier.status(card) != CredentialStatus.active) {
      throw const FormatException('Sample credential could not be verified');
    }
    return card;
  }

  void close() => _client.close();
}
