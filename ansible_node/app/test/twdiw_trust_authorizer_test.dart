import 'dart:convert';

import 'package:ansible_node/services/twdiw_trust_authorizer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'directory uses measured page size, both org types, and deduplicates DID',
    () async {
      final requests = <Uri>[];
      final source = TwdiwHttpIssuerDirectorySource(
        httpClient: MockClient((request) async {
          requests.add(request.url);
          expect(request.url.queryParameters['size'], '20');
          expect(request.headers['cache-control'], 'no-cache, no-store');
          final type = int.parse(request.url.queryParameters['orgType']!);
          final page = int.parse(request.url.queryParameters['page']!);
          if (page > 0) {
            return _json({
              'data': {'dids': []},
            });
          }
          return _json({
            'data': {
              'dids': [_entry(did: type == 1 ? 'did:one' : 'did:one')],
            },
          });
        }),
      );

      final entries = await source.fetchAll();

      expect(entries.map((entry) => entry.did), ['did:one']);
      expect(requests, hasLength(4));
      expect(requests.map((uri) => uri.queryParameters['orgType']).toSet(), {
        '1',
        '2',
      });
    },
  );

  test(
    'shared host preserves every verified organization and issuer DID',
    () async {
      final entries = [
        TwdiwIssuerDirectoryEntry.tryParse(
          _entry(did: 'did:one', taxId: '111'),
        )!,
        TwdiwIssuerDirectoryEntry.tryParse(
          _entry(did: 'did:two', taxId: '222'),
        )!,
      ];
      final authorizer = TwdiwProductionIssuerAuthorizer(
        directorySource: _Directory(entries),
        registryVerifier: _Registry({
          'did:one': TwdiwRegistryVerification.verified,
          'did:two': TwdiwRegistryVerification.verified,
        }),
      );

      final result = await authorizer.authorize(
        Uri.parse('https://shared.wallet.gov.tw/offer?id=private'),
      );

      expect(result.allOrganizationIds, {'111', '222'});
      expect(result.allIssuerDids, {'did:one', 'did:two'});
      expect(result.allowedOrigins, {'https://shared.wallet.gov.tw'});
      expect(result.registryVerified, isTrue);
    },
  );

  test(
    'shared host fails closed when any matching row is unverified',
    () async {
      final entries = [
        TwdiwIssuerDirectoryEntry.tryParse(_entry(did: 'did:one'))!,
        TwdiwIssuerDirectoryEntry.tryParse(_entry(did: 'did:two'))!,
      ];
      final authorizer = TwdiwProductionIssuerAuthorizer(
        directorySource: _Directory(entries),
        registryVerifier: _Registry({
          'did:one': TwdiwRegistryVerification.verified,
          'did:two': TwdiwRegistryVerification.unavailable,
        }),
      );

      await expectLater(
        authorizer.authorize(Uri.parse('https://shared.wallet.gov.tw/offer')),
        throwsA(
          isA<TwdiwTrustException>().having(
            (error) => error.code,
            'code',
            'registry_unavailable',
          ),
        ),
      );
    },
  );

  test('ambiguous URL spellings are refused', () async {
    final authorizer = TwdiwProductionIssuerAuthorizer(
      directorySource: _Directory(const []),
      registryVerifier: _Registry(const {}),
    );

    for (final value in [
      'http://shared.wallet.gov.tw/offer',
      'https://user@shared.wallet.gov.tw/offer',
      'https://shared.wallet.gov.tw:444/offer',
      'https://shared.wallet.gov.tw./offer',
      'https://shared.wallet.gov.tw/%2e%2e/offer',
    ]) {
      await expectLater(
        authorizer.authorize(Uri.parse(value)),
        throwsA(isA<TwdiwTrustException>()),
      );
    }
  });

  test('ABI decoder reads historical and current registry records', () {
    final organization = jsonEncode({'taxId': '111', 'name': 'Issuer'});
    final historical = _tuple(
      ['did:key:issuer', 'signed-document', organization],
      [2, 9, 0],
    );
    final decodedHistorical = TwdiwArbitrumRegistryVerifier.decodeRegistryInput(
      '0x${TwdiwArbitrumRegistryVerifier.historicalSelector}${_hex(historical)}',
    );
    expect(decodedHistorical?.did, 'did:key:issuer');
    expect(decodedHistorical?.organizationJson, organization);
    expect(decodedHistorical?.orgType, 2);
    expect(decodedHistorical?.orgGroup, 9);

    final currentTuple = _tuple(
      ['signed-document', organization],
      [2, 9, 0],
      headWords: 5,
    );
    final current = <int>[..._word(32), ...currentTuple];
    final decodedCurrent = TwdiwArbitrumRegistryVerifier.decodeCurrentRecord(
      '0x${_hex(current)}',
    );
    expect(decodedCurrent?.signedDidDocument, 'signed-document');
    expect(decodedCurrent?.revoked, isFalse);
  });
}

Map<String, Object?> _entry({required String did, String taxId = '111'}) => {
  'id': did,
  'did': 'signed-$did',
  'org': {
    'name': 'Issuer',
    'taxId': taxId,
    'issuerMetadataBaseURL': 'https://shared.wallet.gov.tw',
    'serviceBaseURL': 'https://shared.wallet.gov.tw',
  },
  'orgType': 1,
  'orgGroup': 2,
  'onChainHistory': [
    {
      'net': 'arbitrum',
      'scAddress': TwdiwArbitrumRegistryVerifier.registryContract,
      'txHash': '0x1234',
      'status': 1,
      'createdAt': 1,
    },
  ],
};

http.Response _json(Object value) => http.Response(
  jsonEncode(value),
  200,
  headers: {'content-type': 'application/json'},
);

class _Directory implements TwdiwIssuerDirectorySource {
  const _Directory(this.entries);
  final List<TwdiwIssuerDirectoryEntry> entries;
  @override
  Future<List<TwdiwIssuerDirectoryEntry>> fetchAll() async => entries;
}

class _Registry implements TwdiwRegistryVerifier {
  const _Registry(this.results);
  final Map<String, TwdiwRegistryVerification> results;
  @override
  Future<Map<String, TwdiwRegistryVerification>> verify(
    List<TwdiwIssuerDirectoryEntry> issuers,
  ) async => results;
}

List<int> _tuple(
  List<String> strings,
  List<int> integers, {
  int headWords = 6,
}) {
  final head = List<int>.filled(headWords * 32, 0);
  final tail = <int>[];
  for (var index = 0; index < strings.length; index++) {
    final bytes = utf8.encode(strings[index]);
    final offset = head.length + tail.length;
    head.setRange(index * 32, index * 32 + 32, _word(offset));
    tail.addAll([
      ..._word(bytes.length),
      ...bytes,
      ...List<int>.filled((32 - bytes.length % 32) % 32, 0),
    ]);
  }
  for (var index = 0; index < integers.length; index++) {
    final word = strings.length + index;
    if (word < headWords) {
      head.setRange(word * 32, word * 32 + 32, _word(integers[index]));
    }
  }
  return [...head, ...tail];
}

List<int> _word(int value) {
  final result = List<int>.filled(32, 0);
  var remaining = value;
  for (var index = 31; index >= 24; index--) {
    result[index] = remaining & 0xff;
    remaining >>= 8;
  }
  return result;
}

String _hex(List<int> bytes) =>
    bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
