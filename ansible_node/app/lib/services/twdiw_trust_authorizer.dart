// Portions of this implementation are derived from bonds-tw/backupTW-iOS
// (Apache License 2.0), TrustListFetcher.swift, IssuerAuthorization.swift,
// and TWDIWOnChainVerifier.swift, upstream commit
// 413c827487624bcb5b0bdb93b1560910c2713f75. Modified for Dart and Elix.

import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'twdiw_oid4vci_client.dart';

class TwdiwTrustException extends TwdiwOid4vciException {
  const TwdiwTrustException(super.code, super.message, {super.statusCode});
}

class TwdiwOnChainRecord {
  const TwdiwOnChainRecord({
    required this.network,
    required this.contractAddress,
    required this.transactionHash,
    required this.status,
    this.createdAt,
  });

  final String network;
  final String contractAddress;
  final String transactionHash;
  final int status;
  final DateTime? createdAt;
}

class TwdiwIssuerDirectoryEntry {
  const TwdiwIssuerDirectoryEntry({
    required this.did,
    required this.organizationId,
    required this.signedDidDocument,
    required this.organization,
    required this.orgType,
    required this.orgGroup,
    required this.onChainRecords,
    this.issuerMetadataBaseUrl,
    this.serviceBaseUrl,
  });

  final String did;
  final String organizationId;
  final String signedDidDocument;
  final Map<String, Object?> organization;
  final int orgType;
  final int orgGroup;
  final List<TwdiwOnChainRecord> onChainRecords;
  final Uri? issuerMetadataBaseUrl;
  final Uri? serviceBaseUrl;

  Iterable<Uri> get trustedBaseUrls sync* {
    if (issuerMetadataBaseUrl case final value?) yield value;
    if (serviceBaseUrl case final value?) yield value;
  }

  TwdiwOnChainRecord? get newestOnChainRecord {
    if (onChainRecords.isEmpty) return null;
    final records = [...onChainRecords]
      ..sort(
        (left, right) =>
            (left.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0))
                .compareTo(
                  right.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0),
                ),
      );
    return records.last;
  }

  static TwdiwIssuerDirectoryEntry? tryParse(Map<Object?, Object?> raw) {
    final did = raw['id'];
    final org = raw['org'];
    if (did is! String || did.isEmpty || org is! Map) return null;
    final organization = <String, Object?>{
      for (final entry in org.entries)
        if (entry.key is String) entry.key as String: entry.value,
    };
    final records = <TwdiwOnChainRecord>[];
    final history = raw['onChainHistory'];
    if (history is List) {
      for (final value in history) {
        if (value is! Map) continue;
        final network = value['net'];
        final contract = value['scAddress'];
        final hash = value['txHash'];
        if (network is! String || contract is! String || hash is! String) {
          continue;
        }
        records.add(
          TwdiwOnChainRecord(
            network: network,
            contractAddress: contract,
            transactionHash: hash,
            status: _integer(value['status']) ?? 0,
            createdAt: _date(value['createdAt']),
          ),
        );
      }
    }
    final issuerBase = _safeBaseUri(organization['issuerMetadataBaseURL']);
    final serviceBase = _safeBaseUri(organization['serviceBaseURL']);
    return TwdiwIssuerDirectoryEntry(
      did: did,
      organizationId:
          (organization['taxId'] is String &&
              (organization['taxId'] as String).isNotEmpty)
          ? organization['taxId'] as String
          : did,
      signedDidDocument: raw['did'] is String ? raw['did'] as String : '',
      organization: Map.unmodifiable(organization),
      orgType: _integer(raw['orgType']) ?? 0,
      orgGroup: _integer(raw['orgGroup']) ?? 0,
      onChainRecords: List.unmodifiable(records),
      issuerMetadataBaseUrl: issuerBase,
      serviceBaseUrl: serviceBase,
    );
  }
}

abstract interface class TwdiwIssuerDirectorySource {
  Future<List<TwdiwIssuerDirectoryEntry>> fetchAll();
}

class TwdiwHttpIssuerDirectorySource implements TwdiwIssuerDirectorySource {
  TwdiwHttpIssuerDirectorySource({http.Client? httpClient, Uri? endpoint})
    : _http = httpClient ?? http.Client(),
      endpoint = endpoint ?? Uri.parse(_productionEndpoint);

  static const _productionEndpoint = 'https://frontend.wallet.gov.tw/api/did';
  static const _pageSize = 20;
  static const _maxBodyBytes = 2 * 1024 * 1024;

  final http.Client _http;
  final Uri endpoint;

  @override
  Future<List<TwdiwIssuerDirectoryEntry>> fetchAll() async {
    final all = <TwdiwIssuerDirectoryEntry>[];
    for (final orgType in const [1, 2]) {
      for (var page = 0; ; page++) {
        final uri = endpoint.replace(
          queryParameters: {
            'size': '$_pageSize',
            'page': '$page',
            'orgType': '$orgType',
            'status': '1',
          },
        );
        final request = http.Request('GET', uri)
          ..followRedirects = false
          ..headers.addAll({
            'accept': 'application/json',
            'cache-control': 'no-cache, no-store',
            'pragma': 'no-cache',
          });
        final response = await _http
            .send(request)
            .timeout(const Duration(seconds: 20));
        final bytes = await _boundedBody(response, _maxBodyBytes);
        if (response.isRedirect ||
            response.statusCode < 200 ||
            response.statusCode >= 300) {
          throw TwdiwTrustException(
            response.isRedirect ? 'trust_list_redirect' : 'trust_list_failed',
            'The official issuer directory could not be checked.',
            statusCode: response.statusCode,
          );
        }
        final entries = _parsePage(bytes);
        if (entries.isEmpty) break;
        all.addAll(entries);
      }
    }
    if (all.isEmpty) {
      throw const TwdiwTrustException(
        'trust_list_empty',
        'The official issuer directory returned no issuers.',
      );
    }
    final byDid = <String, TwdiwIssuerDirectoryEntry>{};
    for (final entry in all) {
      byDid.putIfAbsent(entry.did, () => entry);
    }
    return List.unmodifiable(byDid.values);
  }

  static List<TwdiwIssuerDirectoryEntry> _parsePage(List<int> bytes) {
    try {
      final root = jsonDecode(utf8.decode(bytes));
      if (root is! Map || root['data'] is! Map) return const [];
      final data = root['data'] as Map;
      final Object? rawEntries = data['dids'];
      final entries = rawEntries is List
          ? rawEntries
          : data['id'] is String
          ? [data]
          : const <Object?>[];
      return entries
          .whereType<Map>()
          .map((entry) => TwdiwIssuerDirectoryEntry.tryParse(entry))
          .whereType<TwdiwIssuerDirectoryEntry>()
          .toList(growable: false);
    } on FormatException {
      throw const TwdiwTrustException(
        'trust_list_malformed',
        'The official issuer directory response was malformed.',
      );
    }
  }
}

enum TwdiwRegistryVerification { verified, notAnchored, mismatch, unavailable }

abstract interface class TwdiwRegistryVerifier {
  Future<Map<String, TwdiwRegistryVerification>> verify(
    List<TwdiwIssuerDirectoryEntry> issuers,
  );
}

class TwdiwArbitrumRegistryVerifier implements TwdiwRegistryVerifier {
  TwdiwArbitrumRegistryVerifier({http.Client? httpClient, Uri? rpcEndpoint})
    : _http = httpClient ?? http.Client(),
      rpcEndpoint = rpcEndpoint ?? Uri.parse('https://arb1.arbitrum.io/rpc');

  static const network = 'arbitrum';
  static const registryContract = '0x84172caf8dd126c76f1fa8a2733ca3233264d31f';
  static const historicalSelector = 'f6e0d282';
  static const currentSelector = 'fba6fe49';

  final http.Client _http;
  final Uri rpcEndpoint;

  @override
  Future<Map<String, TwdiwRegistryVerification>> verify(
    List<TwdiwIssuerDirectoryEntry> issuers,
  ) async {
    final results = <String, TwdiwRegistryVerification>{
      for (final issuer in issuers)
        issuer.did: TwdiwRegistryVerification.notAnchored,
    };
    final work = <(TwdiwIssuerDirectoryEntry, TwdiwOnChainRecord, String)>[];
    for (final issuer in {for (final item in issuers) item.did: item}.values) {
      final record = issuer.newestOnChainRecord;
      if (record == null) continue;
      final call = currentRecordCallData(issuer.did);
      if (call == null) {
        results[issuer.did] = TwdiwRegistryVerification.mismatch;
        continue;
      }
      work.add((issuer, record, call));
    }
    if (work.isEmpty) return results;

    final calls = <Map<String, Object?>>[];
    for (var index = 0; index < work.length; index++) {
      final item = work[index];
      calls.addAll([
        {
          'jsonrpc': '2.0',
          'id': index * 3,
          'method': 'eth_getTransactionByHash',
          'params': [item.$2.transactionHash],
        },
        {
          'jsonrpc': '2.0',
          'id': index * 3 + 1,
          'method': 'eth_getTransactionReceipt',
          'params': [item.$2.transactionHash],
        },
        {
          'jsonrpc': '2.0',
          'id': index * 3 + 2,
          'method': 'eth_call',
          'params': [
            {'to': registryContract, 'data': item.$3},
            'latest',
          ],
        },
      ]);
    }

    try {
      final request = http.Request('POST', rpcEndpoint)
        ..followRedirects = false
        ..headers.addAll({
          'content-type': 'application/json',
          'cache-control': 'no-cache, no-store',
          'pragma': 'no-cache',
        })
        ..body = jsonEncode(calls);
      final response = await _http
          .send(request)
          .timeout(const Duration(seconds: 20));
      final bytes = await _boundedBody(response, 4 * 1024 * 1024);
      if (response.isRedirect ||
          response.statusCode < 200 ||
          response.statusCode >= 300) {
        throw const FormatException('RPC request failed.');
      }
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! List) throw const FormatException('RPC batch malformed.');
      final byId = <int, Map>{};
      for (final reply in decoded.whereType<Map>()) {
        final id = _integer(reply['id']);
        if (id != null) byId[id] = reply;
      }
      for (var index = 0; index < work.length; index++) {
        final item = work[index];
        final replies = [
          byId[index * 3],
          byId[index * 3 + 1],
          byId[index * 3 + 2],
        ];
        if (replies.any((value) => value == null) ||
            replies.whereType<Map>().any(_infrastructureError)) {
          results[item.$1.did] = TwdiwRegistryVerification.unavailable;
          continue;
        }
        results[item.$1.did] = _check(
          item.$1,
          item.$2,
          replies[0]!['result'] is Map ? replies[0]!['result'] as Map : null,
          replies[1]!['result'] is Map ? replies[1]!['result'] as Map : null,
          replies[2]!['result'] is String
              ? decodeCurrentRecord(replies[2]!['result'] as String)
              : null,
        );
      }
    } on Object {
      for (final item in work) {
        results[item.$1.did] = TwdiwRegistryVerification.unavailable;
      }
    }
    return results;
  }

  static bool _infrastructureError(Map reply) {
    final error = reply['error'];
    if (error is! Map) return false;
    final message = error['message']?.toString().toLowerCase() ?? '';
    return !message.contains('execution reverted');
  }

  static TwdiwRegistryVerification _check(
    TwdiwIssuerDirectoryEntry issuer,
    TwdiwOnChainRecord record,
    Map? transaction,
    Map? receipt,
    TwdiwCurrentRegistryRecord? current,
  ) {
    final input = transaction?['input'];
    final historical = input is String ? decodeRegistryInput(input) : null;
    final valid =
        record.network.toLowerCase() == network &&
        record.contractAddress.toLowerCase() == registryContract &&
        record.status == 1 &&
        transaction != null &&
        receipt != null &&
        transaction['hash']?.toString().toLowerCase() ==
            record.transactionHash.toLowerCase() &&
        transaction['to']?.toString().toLowerCase() == registryContract &&
        receipt['status'] == '0x1' &&
        transaction['blockNumber'] is String &&
        historical != null &&
        historical.did == issuer.did &&
        historical.signedDidDocument == issuer.signedDidDocument &&
        historical.orgType == issuer.orgType &&
        historical.orgGroup == issuer.orgGroup &&
        _jsonEqual(historical.organizationJson, issuer.organization) &&
        current != null &&
        current.signedDidDocument == issuer.signedDidDocument &&
        current.orgType == issuer.orgType &&
        current.orgGroup == issuer.orgGroup &&
        !current.revoked &&
        _jsonEqual(current.organizationJson, issuer.organization);
    return valid
        ? TwdiwRegistryVerification.verified
        : TwdiwRegistryVerification.mismatch;
  }

  static TwdiwHistoricalRegistryInput? decodeRegistryInput(String input) {
    final hex = input.startsWith('0x') ? input.substring(2) : input;
    if (hex.length < 8 ||
        hex.substring(0, 8).toLowerCase() != historicalSelector) {
      return null;
    }
    final bytes = _hexBytes(hex.substring(8));
    if (bytes == null || bytes.length < 192) return null;
    final did = _abiString(bytes, 0, headWords: 6);
    final signed = _abiString(bytes, 1, headWords: 6);
    final org = _abiString(bytes, 2, headWords: 6);
    final orgType = _abiInteger(bytes, 3);
    final orgGroup = _abiInteger(bytes, 4);
    if (did == null ||
        signed == null ||
        org == null ||
        orgType == null ||
        orgGroup == null) {
      return null;
    }
    return TwdiwHistoricalRegistryInput(did, signed, org, orgType, orgGroup);
  }

  static String? currentRecordCallData(String did) {
    final value = utf8.encode(did);
    if (value.isEmpty || value.length > 4096) return null;
    final bytes = <int>[
      ..._abiWord(32),
      ..._abiWord(value.length),
      ...value,
      ...List<int>.filled((32 - value.length % 32) % 32, 0),
    ];
    return '0x$currentSelector${_hex(bytes)}';
  }

  static TwdiwCurrentRegistryRecord? decodeCurrentRecord(String result) {
    final hex = result.startsWith('0x') ? result.substring(2) : result;
    final bytes = _hexBytes(hex);
    if (bytes == null || bytes.length < 32) return null;
    final base = _abiInteger(bytes, 0);
    if (base == null || base < 32 || base > bytes.length - 160) return null;
    final signed = _abiString(bytes, 0, base: base, headWords: 5);
    final org = _abiString(bytes, 1, base: base, headWords: 5);
    final orgType = _abiInteger(bytes, 2, base: base);
    final orgGroup = _abiInteger(bytes, 3, base: base);
    final revoked = _abiInteger(bytes, 4, base: base);
    if (signed == null ||
        org == null ||
        orgType == null ||
        orgGroup == null ||
        (revoked != 0 && revoked != 1)) {
      return null;
    }
    return TwdiwCurrentRegistryRecord(
      signed,
      org,
      orgType,
      orgGroup,
      revoked == 1,
    );
  }
}

class TwdiwHistoricalRegistryInput {
  const TwdiwHistoricalRegistryInput(
    this.did,
    this.signedDidDocument,
    this.organizationJson,
    this.orgType,
    this.orgGroup,
  );
  final String did;
  final String signedDidDocument;
  final String organizationJson;
  final int orgType;
  final int orgGroup;
}

class TwdiwCurrentRegistryRecord {
  const TwdiwCurrentRegistryRecord(
    this.signedDidDocument,
    this.organizationJson,
    this.orgType,
    this.orgGroup,
    this.revoked,
  );
  final String signedDidDocument;
  final String organizationJson;
  final int orgType;
  final int orgGroup;
  final bool revoked;
}

/// Fetches one fresh directory snapshot per authorizer instance. Construct a
/// fresh instance for each collection attempt; both authorization gates then
/// share the same immutable snapshot.
class TwdiwProductionIssuerAuthorizer implements TwdiwIssuerAuthorizer {
  TwdiwProductionIssuerAuthorizer({
    TwdiwIssuerDirectorySource? directorySource,
    TwdiwRegistryVerifier? registryVerifier,
  }) : _directorySource = directorySource ?? TwdiwHttpIssuerDirectorySource(),
       _registryVerifier = registryVerifier ?? TwdiwArbitrumRegistryVerifier();

  final TwdiwIssuerDirectorySource _directorySource;
  final TwdiwRegistryVerifier _registryVerifier;
  Future<List<TwdiwIssuerDirectoryEntry>>? _snapshot;

  @override
  Future<TwdiwIssuerAuthorization> authorize(Uri candidate) async {
    final host = _normalizedHost(candidate);
    final directory = await (_snapshot ??= _directorySource.fetchAll());
    final matches = directory
        .where((entry) {
          return entry.trustedBaseUrls.any((base) {
            try {
              return _normalizedHost(base) == host;
            } on TwdiwTrustException {
              return false;
            }
          });
        })
        .toList(growable: false);
    if (matches.isEmpty) {
      throw const TwdiwTrustException(
        'issuer_not_trusted',
        'This issuer is not in the official TWDIW directory.',
      );
    }

    final verification = await _registryVerifier.verify(matches);
    final verdicts = matches.map((entry) => verification[entry.did]).toList();
    if (verdicts.contains(TwdiwRegistryVerification.mismatch)) {
      throw const TwdiwTrustException(
        'registry_mismatch',
        'The issuer directory and registry do not agree.',
      );
    }
    if (verdicts.contains(TwdiwRegistryVerification.notAnchored)) {
      throw const TwdiwTrustException(
        'registry_not_anchored',
        'The issuer has no current registry anchor.',
      );
    }
    if (verdicts.any((value) => value != TwdiwRegistryVerification.verified)) {
      throw const TwdiwTrustException(
        'registry_unavailable',
        'The issuer registry could not be checked.',
      );
    }

    final organizations = matches.map((entry) => entry.organizationId).toSet();
    final issuerDids = matches.map((entry) => entry.did).toSet();
    final origins = matches
        .expand((entry) => entry.trustedBaseUrls)
        .map(_originString)
        .toSet();
    return TwdiwIssuerAuthorization(
      organizationId: organizations.first,
      issuerDid: issuerDids.first,
      canonicalOrigin: Uri(scheme: 'https', host: host),
      registryVerified: true,
      matchingOrganizationIds: Set.unmodifiable(organizations),
      trustedIssuerDids: Set.unmodifiable(issuerDids),
      allowedOrigins: Set.unmodifiable(origins),
    );
  }
}

String _normalizedHost(Uri uri) {
  final raw = uri.toString().toLowerCase();
  final host = uri.host;
  if (uri.scheme != 'https') {
    throw const TwdiwTrustException('not_https', 'Issuer URL must use HTTPS.');
  }
  if (uri.userInfo.isNotEmpty || host.isEmpty) {
    throw const TwdiwTrustException(
      'ambiguous_url',
      'Issuer URL is ambiguous.',
    );
  }
  if (uri.hasPort && uri.port != 443) {
    throw const TwdiwTrustException(
      'unexpected_port',
      'Issuer URL uses an unexpected port.',
    );
  }
  if (host.endsWith('.') || !RegExp(r'^[A-Za-z0-9.-]+$').hasMatch(host)) {
    throw const TwdiwTrustException(
      'ambiguous_host',
      'Issuer host is not plain ASCII.',
    );
  }
  if (raw.contains('%2e') || raw.contains('/..') || raw.contains('..%2f')) {
    throw const TwdiwTrustException(
      'ambiguous_path',
      'Issuer path is not normalized.',
    );
  }
  return host.toLowerCase();
}

String _originString(Uri uri) {
  final host = _normalizedHost(uri);
  return Uri(scheme: 'https', host: host).toString();
}

Uri? _safeBaseUri(Object? value) {
  if (value is! String || value.isEmpty) return null;
  final uri = Uri.tryParse(value);
  if (uri == null) return null;
  try {
    _normalizedHost(uri);
    return uri;
  } on TwdiwTrustException {
    return null;
  }
}

Future<List<int>> _boundedBody(
  http.StreamedResponse response,
  int maximum,
) async {
  final bytes = <int>[];
  await for (final chunk in response.stream) {
    bytes.addAll(chunk);
    if (bytes.length > maximum) {
      throw const TwdiwTrustException(
        'trust_response_too_large',
        'A trust verification response was too large.',
      );
    }
  }
  return bytes;
}

int? _integer(Object? value) => switch (value) {
  int number => number,
  num number when number.isFinite && number == number.roundToDouble() =>
    number.toInt(),
  _ => null,
};

DateTime? _date(Object? value) {
  final number = value is num ? value.toDouble() : null;
  return number == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(
          (number * 1000).round(),
          isUtc: true,
        );
}

Uint8List? _hexBytes(String value) {
  if (value.length.isOdd || !RegExp(r'^[0-9a-fA-F]*$').hasMatch(value)) {
    return null;
  }
  return Uint8List.fromList([
    for (var index = 0; index < value.length; index += 2)
      int.parse(value.substring(index, index + 2), radix: 16),
  ]);
}

String _hex(List<int> bytes) =>
    bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

List<int> _abiWord(int value) {
  if (value < 0) return const [];
  final bytes = List<int>.filled(32, 0);
  var remaining = value;
  for (var index = 31; index >= 24; index--) {
    bytes[index] = remaining & 0xff;
    remaining >>= 8;
  }
  return remaining == 0 ? bytes : const [];
}

int? _abiInteger(List<int> data, int word, {int base = 0}) {
  final start = base + word * 32;
  if (start < 0 ||
      start + 32 > data.length ||
      data.sublist(start, start + 24).any((byte) => byte != 0)) {
    return null;
  }
  var value = 0;
  for (final byte in data.sublist(start + 24, start + 32)) {
    value = value * 256 + byte;
  }
  return value;
}

String? _abiString(
  List<int> data,
  int headWord, {
  int base = 0,
  required int headWords,
}) {
  final offset = _abiInteger(data, headWord, base: base);
  if (offset == null || offset < headWords * 32 || offset % 32 != 0) {
    return null;
  }
  final start = base + offset;
  if (start < 0 || start + 32 > data.length) return null;
  final length = _abiInteger(data, 0, base: start);
  if (length == null || length > data.length - start - 32) return null;
  try {
    return utf8.decode(data.sublist(start + 32, start + 32 + length));
  } on FormatException {
    return null;
  }
}

bool _jsonEqual(String encoded, Map<String, Object?> expected) {
  try {
    return _canonicalJson(jsonDecode(encoded)) == _canonicalJson(expected);
  } on FormatException {
    return false;
  }
}

String _canonicalJson(Object? value) {
  Object? normalize(Object? item) {
    if (item is Map) {
      final keys = item.keys.whereType<String>().toList()..sort();
      return {for (final key in keys) key: normalize(item[key])};
    }
    if (item is List) return item.map(normalize).toList(growable: false);
    return item;
  }

  return jsonEncode(normalize(value));
}
