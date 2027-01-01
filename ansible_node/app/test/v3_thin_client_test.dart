import 'dart:convert';

import 'package:ansible_node/screens/settings_home_screen.dart';
import 'package:ansible_node/screens/v3_thin_client_shell.dart';
import 'package:ansible_node/services/app_view_timeline_client.dart';
import 'package:ansible_node/services/client_integrity_service.dart';
import 'package:ansible_node/services/forum_host_client.dart';
import 'package:ansible_node/services/v3_relay_client.dart';
import 'package:ansible_node/services/v3_session_store.dart';
import 'package:ansible_node/services/v3_thin_client_service.dart';
import 'package:ansible_store/ansible_store.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeIntegrityAdapter implements ClientIntegrityPlatformAdapter {
  _FakeIntegrityAdapter({
    this.platformName = 'ios_app_attest',
    this.supported = true,
  });

  @override
  final String platformName;
  final bool supported;

  @override
  Future<bool> isSupported() async => supported;

  @override
  Future<ClientIntegrityProof> attest({
    required ClientIntegrityChallenge challenge,
  }) async {
    return ClientIntegrityProof(
      platform: platformName,
      challengeId: challenge.challengeId,
      keyId: 'fake-key-id',
      attestationObject: 'fake-attestation-b64',
    );
  }
}

void main() {
  test(
    'V3SessionStore persists lightweight session and drops expired sessions',
    () async {
      final store = V3SessionStore(storage: InMemoryV3Store());
      expect(await store.load(), isNull);

      final active = V3SessionState(
        sessionId: 'sess-1',
        sessionToken: 'elix_v3_token',
        account: const V3AccountState(
          did: 'did:elix:ztest001',
          handle: 'alice',
          custodyClass: 'hosted_custody',
          trustTier: V3TrustTier.lv1SmsHuman,
          reputationTier: 'sms_verified',
        ),
        integrityPlatform: 'ios_app_attest',
        expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
      );

      await store.save(active);
      final loaded = await store.load();
      expect(loaded, isNotNull);
      expect(loaded!.account.did, 'did:elix:ztest001');
      expect(loaded.account.custodyClass, 'hosted_custody');
      expect(loaded.account.trustTier, V3TrustTier.lv1SmsHuman);

      final expired = V3SessionState(
        sessionId: 'sess-old',
        sessionToken: 'elix_v3_expired',
        account: active.account,
        expiresAt: DateTime.now().toUtc().subtract(const Duration(minutes: 1)),
      );
      await store.save(expired);
      expect(await store.load(), isNull);
    },
  );

  test('ClientIntegrityService throws reason-coded fallback when hardware unsupported', () async {
    final service = ClientIntegrityService(
      adapter: _FakeIntegrityAdapter(
        platformName: 'android_play_integrity',
        supported: false,
      ),
    );

    await expectLater(
      () => service.obtainProof(
        action: 'auth_register',
        fetchChallenge: (platform, action) async => ClientIntegrityChallenge(
          challengeId: 'ic_1',
          nonce: 'nonce-1',
          platform: platform,
          action: action,
        ),
      ),
      throwsA(
        isA<ClientIntegrityException>()
            .having(
              (e) => e.reasonCode,
              'reasonCode',
              'client_integrity_unsupported',
            )
            .having(
              (e) => e.fallbackHint,
              'fallbackHint',
              'web_recaptcha_available',
            ),
      ),
    );
  });

  test('V3ThinClientService authenticates via P0 gate, reads AppView, and writes direct signed content', () async {
    var serverTrustTier = 0;

    final mockHttp = MockClient((request) async {
      final path = request.url.path;
      if (path == '/api/v1/integrity/challenges') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'challenge_id': 'ic_test_1',
            'nonce': 'nonce-abc',
            'platform': body['platform'],
            'action': body['action'],
          }),
          201,
        );
      }

      if (path == '/api/v3/auth/email/verify') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['client_integrity']['platform'], 'ios_app_attest');
        expect(body['client_integrity']['challenge_id'], 'ic_test_1');
        return http.Response(
          jsonEncode({
            'account': {
              'did': 'did:elix:zhosted001',
              'handle': 'alice',
              'custody_class': 'hosted_custody',
              'trust_tier': serverTrustTier,
              'reputation_tier': 'basic',
            },
            'session': {
              'session_id': 'sid-1',
              'session_token': 'elix_v3_bearer_123',
              'integrity_platform': 'ios_app_attest',
              'expires_at': DateTime.now()
                  .toUtc()
                  .add(const Duration(days: 7))
                  .toIso8601String(),
            },
          }),
          201,
        );
      }

      if (path == '/api/v3/auth/me') {
        expect(request.headers['authorization'], 'Bearer elix_v3_bearer_123');
        return http.Response(
          jsonEncode({
            'account': {
              'did': 'did:elix:zhosted001',
              'handle': 'alice',
              'custody_class': 'hosted_custody',
              'trust_tier': serverTrustTier,
              'reputation_tier': serverTrustTier == 1
                  ? 'sms_verified'
                  : 'basic',
            },
          }),
          200,
        );
      }

      if (path == '/api/v3/content') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(request.headers['authorization'], 'Bearer elix_v3_bearer_123');
        expect(body.containsKey('signature'), isFalse); // Server-signed!
        if (serverTrustTier < 1) {
          return http.Response(
            jsonEncode({
              'error': 'posting_requires_tier',
              'required_trust_tier': 1,
              'current_trust_tier': 0,
            }),
            403,
          );
        }
        return http.Response(
          jsonEncode({
            'accepted': true,
            'publication_id': 'pub_v3_1',
            'sequence': 77,
            'author_did': 'did:elix:zhosted001',
            'entity_type': body['entity_type'],
            'entity_id': 'thr_1',
            'custody_class': 'hosted_custody',
          }),
          202,
        );
      }

      if (path == '/api/v1/explore') {
        return http.Response(
          jsonEncode({
            'items': [
              {
                'author_did': 'did:elix:zauthor1',
                'entity_type': 'thread',
                'entity_id': 'thr_10',
                'created_at': '2026-12-09T03:00:00Z',
                'payload': {'title': 'Welcome to Elix V3', 'content': 'Hello'},
                'reputation_tier': 'verified_human',
              },
            ],
            'has_more': false,
          }),
          200,
        );
      }

      if (path == '/api/v1/forum-host/boards') {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'boards': [
                {
                  'hosted_board_id': 'board_tw',
                  'title': '台灣時事',
                  'description': '真人討論區',
                  'posting_policy': {'min_post_tier': 'sms_verified'},
                },
              ],
            }),
          ),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      }

      return http.Response('{"error":"not_found"}', 404);
    });

    final relayClient = V3RelayClient(
      baseUrl: 'https://relay.elix.cool',
      client: mockHttp,
    );
    final appViewClient = AppViewTimelineClient(
      baseUrl: 'https://relay.elix.cool',
      client: mockHttp,
    );
    final forumHostClient = ForumHostClient(
      baseUrl: 'https://relay.elix.cool',
      client: mockHttp,
    );

    final service = V3ThinClientService(
      relayClient: relayClient,
      appViewClient: appViewClient,
      forumHostClient: forumHostClient,
      integrityService: ClientIntegrityService(
        adapter: _FakeIntegrityAdapter(),
      ),
      sessionStore: V3SessionStore(storage: InMemoryV3Store()),
      clientTypeOverride: 'ios',
    );

    // 1. Zero-login AppView & board reads work before signing in.
    final explore = await service.fetchExploreFeed();
    expect(explore.items.length, 1);
    final boards = await service.fetchPublicBoards();
    expect(boards.first['title'], '台灣時事');

    // 2. Register hosted account with P0 integrity proof.
    final session = await service.verifyEmailAuth(
      email: 'alice@example.test',
      challengeId: 'email-challenge',
      code: '123456',
    );
    expect(session.account.did, 'did:elix:zhosted001');
    expect(session.account.custodyClass, 'hosted_custody');
    expect(service.trustTier, V3TrustTier.lv0Guest);

    // 3. Private content fails closed on the client before any network call.
    await expectLater(
      () => relayClient.submitOp(
        sessionToken: session.sessionToken,
        entityType: 'note',
        opType: 'insert',
        payload: {'visibility': 'private', 'content': 'secret'},
      ),
      throwsA(
        isA<V3RelayException>().having(
          (e) => e.error,
          'error',
          'private_content_not_relayable',
        ),
      ),
    );

    // 4. Posting into Lv.1 board while Lv.0 returns structured posting_requires_tier.
    await expectLater(
      () => service.createThread(
        boardId: 'board_tw',
        title: 'Test',
        content: 'Blocked',
      ),
      throwsA(
        isA<V3RelayException>()
            .having(
              (e) => e.isPostingTierBlocked,
              'isPostingTierBlocked',
              isTrue,
            )
            .having((e) => e.requiredTrustTier, 'requiredTrustTier', 1),
      ),
    );

    // 5. After server upgrades trust_tier to Lv.1, restoreSession picks it up & post succeeds.
    serverTrustTier = 1;
    await service.restoreSession();
    expect(service.trustTier, V3TrustTier.lv1SmsHuman);

    final receipt = await service.createThread(
      boardId: 'board_tw',
      title: 'Test',
      content: 'Now accepted!',
    );
    expect(receipt.accepted, isTrue);
    expect(receipt.sequence, 77);
    expect(receipt.custodyClass, 'hosted_custody');
  });

  testWidgets(
    'V3ThinClientApp trusts the server-filtered feed even without a display tier',
    (tester) async {
      final mockHttp = MockClient((request) async {
        if (request.url.path == '/api/v1/explore') {
          final filtered = request.url.queryParameters['min_trust_tier'] == '2';
          expect(request.url.queryParameters['limit'], '10');
          return http.Response(
            jsonEncode({
              'items': [
                if (!filtered)
                  {
                    'author_did': 'did:elix:zguest',
                    'entity_type': 'thread',
                    'entity_id': 't2',
                    'created_at': '2026-12-09T03:05:00Z',
                    'payload': {
                      'title': 'Guest thread',
                      'content': 'Guest post',
                    },
                    'reputation_tier': 'basic',
                  },
                {
                  'author_did': 'did:elix:zhuman',
                  'entity_type': 'thread',
                  'entity_id': 't1',
                  'created_at': '2026-12-09T03:00:00Z',
                  'payload': {
                    'title': 'Human thread',
                    'content': 'Verified human post',
                  },
                  // Current Core uses this field for filtering. Some items
                  // lack the deprecated display label.
                  'trust_tier': 2,
                },
              ],
              'has_more': false,
            }),
            200,
          );
        }
        if (request.url.path == '/api/v1/forum-host/boards') {
          return http.Response(jsonEncode({'boards': []}), 200);
        }
        return http.Response('{}', 200);
      });

      final service = V3ThinClientService(
        relayClient: V3RelayClient(
          baseUrl: 'https://relay.elix.cool',
          client: mockHttp,
        ),
        appViewClient: AppViewTimelineClient(
          baseUrl: 'https://relay.elix.cool',
          client: mockHttp,
        ),
        forumHostClient: ForumHostClient(
          baseUrl: 'https://relay.elix.cool',
          client: mockHttp,
        ),
        integrityService: ClientIntegrityService(
          adapter: _FakeIntegrityAdapter(),
        ),
        sessionStore: V3SessionStore(storage: InMemoryV3Store()),
        clientTypeOverride: 'ios',
      );

      await tester.pumpWidget(V3ThinClientApp(service: service));
      await tester.pumpAndSettle();

      expect(find.text('Guest post'), findsOneWidget);
      expect(find.text('Verified human post'), findsOneWidget);

      await tester.tap(find.byKey(const Key('v3_verified_humans_only_filter')));
      await tester.pumpAndSettle();

      expect(find.text('Guest post'), findsNothing);
      expect(find.text('Verified human post'), findsOneWidget);
    },
  );

  testWidgets(
    'SettingsHomeScreen in v3ThinClientMode hides Wallet, Sync, Inbox, and Fediverse rows',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(() => db.close());

      await tester.pumpWidget(
        MaterialApp(
          home: SettingsHomeScreen(
            db: db,
            did: 'did:elix:zhosted001',
            v3ThinClientMode: true,
            v3Account: const V3AccountState(
              did: 'did:elix:zhosted001',
              handle: 'alice',
              custodyClass: 'hosted_custody',
              trustTier: V3TrustTier.lv1SmsHuman,
              reputationTier: 'sms_verified',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('settings_v3_trust_tier_row')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('settings_v3_custody_row')), findsOneWidget);
      expect(find.text('HOSTED CUSTODY · V3 THIN CLIENT'), findsOneWidget);
      expect(find.text('ELIX CORE API · SERVER-SIGNED'), findsOneWidget);
      expect(find.text('LOCAL CUSTODY · PASSKEY SIGNED'), findsNothing);
      expect(find.text('WALLET'), findsNothing);
      expect(find.text('SYNC'), findsNothing);
      expect(find.text('INBOX'), findsNothing);
      expect(find.text('RECOVERY'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('ELIX · V3 · THIN CLIENT'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('ELIX · V3 · THIN CLIENT'), findsOneWidget);
      expect(find.text('ANSIBLE · v0.7.2 · LOCAL-FIRST'), findsNothing);
    },
  );

  testWidgets(
    'V3ThinClientShell shows the credential requirement of legacy NationalityCredential boards without VC jargon',
    (tester) async {
      final mockHttp = MockClient((request) async {
        if (request.url.path == '/api/v1/explore') {
          return http.Response.bytes(
            utf8.encode(jsonEncode({'items': [], 'next_cursor': null})),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (request.url.path == '/api/v1/forum-host/boards') {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'boards': [
                  {
                    'hosted_board_id': '2026',
                    'title': '2026九合一大選',
                    'description': '地方選舉公共討論',
                    'posting_policy': {'min_trust_tier': 'self_custody_did'},
                    'access_policy': {
                      'post': {'requirement': 'member'},
                      'requirements': {
                        'member': {'credential_type': 'NationalityCredential'},
                      },
                    },
                  },
                ],
              }),
            ),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{}', 200);
      });

      final service = V3ThinClientService(
        relayClient: V3RelayClient(
          baseUrl: 'https://relay.elix.cool',
          client: mockHttp,
        ),
        appViewClient: AppViewTimelineClient(
          baseUrl: 'https://relay.elix.cool',
          client: mockHttp,
        ),
        forumHostClient: ForumHostClient(
          baseUrl: 'https://relay.elix.cool',
          client: mockHttp,
        ),
        integrityService: ClientIntegrityService(
          adapter: _FakeIntegrityAdapter(),
        ),
        sessionStore: V3SessionStore(storage: InMemoryV3Store()),
        clientTypeOverride: 'ios',
      );

      await tester.pumpWidget(V3ThinClientApp(service: service));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('v3_nav_1')));
      await tester.pumpAndSettle();

      expect(find.text('2026九合一大選'), findsOneWidget);
      final badge = find.byKey(const Key('v3_board_requirements'));
      expect(badge, findsOneWidget);
      expect(find.byKey(const Key('v3_badge_lv2')), findsNothing);
      final requirement = tester.widget<Text>(badge).data!;
      expect(
        requirement,
        contains('Posting requires the credential specified by this board'),
      );
      expect(requirement, isNot(contains('Lv.2')));
      expect(requirement, isNot(contains('Public reading')));
      expect(find.textContaining('NationalityCredential'), findsNothing);
    },
  );
}
