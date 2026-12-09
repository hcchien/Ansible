import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ansible_did/ansible_did.dart';
import 'package:ansible_node/services/twdiw_oid4vci_client.dart';
import 'package:ansible_node/services/twdiw_status_checker.dart';
import 'package:ansible_store/ansible_store.dart';
import 'package:ansible_vc/ansible_vc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final issuerDid = JwkJcsDid.encodeCoordinates(
    x: List<int>.generate(32, (index) => index + 1),
    y: List<int>.generate(32, (index) => 200 - index),
  );
  final authorization = TwdiwIssuerAuthorization(
    organizationId: '111',
    issuerDid: issuerDid,
    canonicalOrigin: Uri.parse('https://issuer.wallet.gov.tw'),
    registryVerified: true,
    allowedOrigins: const {'https://issuer.wallet.gov.tw'},
  );

  test(
    'does not contact per-card status URL without an independent key anchor',
    () async {
      var requests = 0;
      final checker = TwdiwOnlineStatusChecker(
        keyResolver: const TwdiwNoTrustedStatusKeys(),
        httpClient: MockClient((request) async {
          requests++;
          return http.Response('', 500);
        }),
      );

      final result = await checker.check(
        credential: _credential(issuerDid, 35),
        authorization: authorization,
      );

      expect(result, WalletCredentialStatus.unchecked);
      expect(requests, 0);
    },
  );

  test(
    'trusted, current StatusList2021 bit reports active or revoked',
    () async {
      for (final revoked in [false, true]) {
        final jwt = _statusJwt(
          issuerDid: issuerDid,
          index: 35,
          revoked: revoked,
          expiresAt: DateTime.utc(2026, 9, 1),
        );
        final checker = TwdiwOnlineStatusChecker(
          keyResolver: _Keys(),
          signatureVerifier: _AlwaysValid(),
          now: () => DateTime.utc(2026, 8, 31, 12),
          httpClient: MockClient((request) async {
            expect(request.url.host, 'issuer.wallet.gov.tw');
            return http.Response(jwt, 200);
          }),
        );

        final result = await checker.check(
          credential: _credential(issuerDid, 35),
          authorization: authorization,
        );

        expect(
          result,
          revoked
              ? WalletCredentialStatus.revoked
              : WalletCredentialStatus.active,
        );
      }
    },
  );

  test('expired signed list is stale, not active', () async {
    final checker = TwdiwOnlineStatusChecker(
      keyResolver: _Keys(),
      signatureVerifier: _AlwaysValid(),
      now: () => DateTime.utc(2026, 8, 31, 12),
      httpClient: MockClient(
        (_) async => http.Response(
          _statusJwt(
            issuerDid: issuerDid,
            index: 35,
            revoked: false,
            expiresAt: DateTime.utc(2026, 8, 31, 11),
          ),
          200,
        ),
      ),
    );

    expect(
      await checker.check(
        credential: _credential(issuerDid, 35),
        authorization: authorization,
      ),
      WalletCredentialStatus.stale,
    );
  });

  test('refuses status URL outside verified directory origins', () async {
    var requests = 0;
    final checker = TwdiwOnlineStatusChecker(
      keyResolver: _Keys(),
      signatureVerifier: _AlwaysValid(),
      httpClient: MockClient((_) async {
        requests++;
        return http.Response('', 200);
      }),
    );
    final credential = _credential(
      issuerDid,
      35,
      statusUrl: 'https://issuer.wallet.gov.tw.evil.example/list',
    );

    expect(
      await checker.check(credential: credential, authorization: authorization),
      WalletCredentialStatus.unchecked,
    );
    expect(requests, 0);
  });
}

TwdiwCredential _credential(
  String issuerDid,
  int index, {
  String statusUrl = 'https://issuer.wallet.gov.tw/status/list',
}) => TwdiwCredential(
  serialized: 'credential',
  id: 'urn:credential:1',
  issuerDid: issuerDid,
  subjectDid: issuerDid,
  credentialType: 'ExampleCredential',
  notBefore: DateTime.utc(2026, 8, 30),
  expiresAt: DateTime.utc(2027),
  holderKeyX963: Uint8List(65),
  commitments: const [],
  disclosures: const [],
  status: TwdiwStatusListEntry(
    url: Uri.parse(statusUrl),
    index: index,
    purpose: 'revocation',
  ),
);

String _statusJwt({
  required String issuerDid,
  required int index,
  required bool revoked,
  required DateTime expiresAt,
}) {
  final bits = Uint8List(16 * 1024);
  if (revoked) bits[index ~/ 8] |= 1 << (7 - index % 8);
  final header = _part({
    'alg': 'ES256',
    'kid': 'key-2',
    'jku': 'https://evil.example/keys',
  });
  final payload = _part({
    'iss': issuerDid,
    'nbf': DateTime.utc(2026, 8, 31).millisecondsSinceEpoch ~/ 1000,
    'exp': expiresAt.millisecondsSinceEpoch ~/ 1000,
    'vc': {
      'credentialSubject': {
        'statusPurpose': 'revocation',
        'encodedList': _base64(gzip.encode(bits)),
      },
    },
  });
  return '$header.$payload.${_base64(List<int>.filled(64, 1))}';
}

String _part(Object value) => _base64(utf8.encode(jsonEncode(value)));
String _base64(List<int> value) => base64Url.encode(value).replaceAll('=', '');

class _Keys implements TwdiwTrustedStatusKeyResolver {
  @override
  Future<Map<String, Uint8List>> resolveTrustedKeys({
    required TwdiwCredential credential,
    required TwdiwIssuerAuthorization authorization,
  }) async => {
    'key-2': Uint8List.fromList([0x04, ...List<int>.filled(64, 1)]),
  };
}

class _AlwaysValid implements P256CredentialSignatureVerifier {
  @override
  Future<bool> verify({
    required List<int> publicKeyX963,
    required List<int> message,
    required List<int> derSignature,
  }) async => true;
}
