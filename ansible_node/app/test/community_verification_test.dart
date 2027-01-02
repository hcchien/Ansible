import 'dart:async';
import 'dart:convert';

import 'package:ansible_node/screens/community_verification.dart';
import 'package:ansible_node/services/community_client.dart';
import 'package:ansible_node/services/v3_session_store.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

class _Client extends Fake implements CommunityClient {
  @override
  String get did => 'did:example:reader';
  @override
  String get issuerDid => 'did:example:issuer';
  @override
  Uri get issuer => Uri.parse('https://example.test');
  bool closed = false;
  bool unavailable = false;
  bool revoked = false;
  @override
  void invalidate() {
    closed = true;
  }

  @override
  Future<WitnessResult> me() async {
    if (unavailable) throw StateError('community_unavailable');
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return {
      'phase': revoked ? 'cooldown' : 'active',
      'public': false,
      'version': 1,
      'until': now + 86400,
      if (!revoked)
        'credential': {
          'issuer': issuerDid,
          'subject': did,
          'valid_from': now,
          'valid_until': now + 86400,
          'proof': 'private',
        },
    };
  }

  @override
  Future<WitnessResult> revoke(int version) async {
    revoked = true;
    return me();
  }
}

void main() {
  test(
    'Flutter refuses retired witness actions before signing or sending',
    () async {
      final client = CommunityClient(
        issuer: Uri.parse('http://127.0.0.1'),
        issuerDid: 'did:example:issuer',
        verifyKey: const [],
        httpClient: MockClient((_) async => fail('unexpected request')),
        did: 'did:example:reader',
        device: 'test',
        authorize: (_) async => fail('unexpected authorization'),
        sign: (_) async => fail('unexpected signing'),
      );
      addTearDown(client.httpClient.close);
      for (final action in [
        () => client.apply(accept: true),
        () => client.challenge('id', 1),
        () => client.scan('token'),
        () => client.confirm('token', 'code', 1, accept: true),
        () => client.transfer('id', 1, accept: true),
        () => client.visibility(1, true),
      ]) {
        await expectLater(
          action(),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'reason',
              'issuance_retired',
            ),
          ),
        );
      }
    },
  );

  testWidgets('community verification is limited to existing credentials', (
    tester,
  ) async {
    final account = ValueNotifier(true);
    await tester.pumpWidget(
      MaterialApp(
        home: CommunityVerification(
          client: _Client(),
          account: account,
          current: () => account.value,
          store: InMemoryV3Store(),
          connectivity: const Stream.empty(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('已停止新申請'), findsOneWidget);
    expect(find.text('掃描見證 QR'), findsNothing);
    expect(find.textContaining('簽章已驗證'), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    account.dispose();
  });
  testWidgets('disabled issuer never presents a cached credential as active', (
    tester,
  ) async {
    final client = _Client()..unavailable = true;
    final account = ValueNotifier(true);
    await tester.pumpWidget(
      MaterialApp(
        home: CommunityVerification(
          client: client,
          account: account,
          current: () => account.value,
          store: InMemoryV3Store(),
          connectivity: const Stream.empty(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('服務尚未開放'), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
    expect(find.textContaining('簽章已驗證'), findsNothing);
    client.unavailable = false;
    await tester.tap(find.text('重新整理'));
    await tester.pumpAndSettle();
    expect(find.textContaining('上次線上確認'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    account.dispose();
  });

  testWidgets(
    'account-only credential, offline clearing, revocation and session switch',
    (tester) async {
      final client = _Client();
      final account = ValueNotifier(true);
      final store = InMemoryV3Store();
      final key =
          'elix_cv_v1_${base64Url.encode(utf8.encode(jsonEncode([client.issuer.origin, client.issuerDid, client.did])))}';
      final network = StreamController<List<ConnectivityResult>>();
      await tester.pumpWidget(
        MaterialApp(
          home: CommunityVerification(
            client: client,
            account: account,
            current: () => account.value,
            store: store,
            connectivity: network.stream,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('簽章已驗證'), findsOneWidget);
      expect(find.textContaining('private'), findsNothing);
      expect(await store.read(key), contains('private'));
      expect(find.byType(Switch), findsNothing);
      network.add([ConnectivityResult.none]);
      await tester.pumpAndSettle();
      expect(find.textContaining('簽章已驗證'), findsNothing);
      network.add([ConnectivityResult.wifi]);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('撤銷資格'));
      await tester.tap(find.text('撤銷資格'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('確認'));
      await tester.pumpAndSettle();
      expect(await store.read(key), isNull);
      expect(find.textContaining('資格已失效'), findsOneWidget);
      account.value = false;
      await tester.pumpAndSettle();
      expect(client.closed, isTrue);
      expect(find.textContaining('資格已失效'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      unawaited(network.close());
      account.dispose();
    },
  );
}
