import 'dart:convert';

import 'package:ansible_domain/ansible_domain.dart';
import 'package:ansible_node/screens/v3_verification_widgets.dart';
import 'package:ansible_node/services/app_view_timeline_client.dart';
import 'package:ansible_node/services/client_integrity_service.dart';
import 'package:ansible_node/services/forum_host_client.dart';
import 'package:ansible_node/services/v3_relay_client.dart';
import 'package:ansible_node/services/v3_session_store.dart';
import 'package:ansible_node/services/v3_thin_client_service.dart';
import 'package:ansible_node/services/v3_verification_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _FakeIntegrity implements ClientIntegrityPlatformAdapter {
  @override
  String get platformName => 'ios_app_attest';

  @override
  Future<bool> isSupported() async => true;

  @override
  Future<ClientIntegrityProof> attest({
    required ClientIntegrityChallenge challenge,
  }) async {
    return ClientIntegrityProof(
      platform: platformName,
      challengeId: challenge.challengeId,
      keyId: 'k1',
      attestationObject: 'att1',
    );
  }
}

void main() {
  test('V3ThinClientService completes Lv.1 SMS OTP & Lv.2 Passport NFC and updates session trust_tier', () async {
    final mockHttp = MockClient((request) async {
      final path = request.url.path;
      if (path == '/api/v1/integrity/challenges') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'challenge_id': 'ic_p2',
            'nonce': 'nonce_p2',
            'platform': body['platform'],
            'action': body['action'],
          }),
          201,
        );
      }
      if (path == '/api/v3/auth/register') {
        return http.Response(
          jsonEncode({
            'account': {
              'did': 'did:elix:zp2user',
              'handle': 'bob',
              'custody_class': 'hosted_custody',
              'trust_tier': 0,
              'reputation_tier': 'basic',
            },
            'session': {
              'session_id': 's1',
              'session_token': 'tok_p2',
              'integrity_platform': 'ios_app_attest',
            },
          }),
          201,
        );
      }
      if (path == '/api/v3/verify/sms/start') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['phone'], '0912345678');
        return http.Response(
          jsonEncode({'challenge_id': 'sms_ch_1', 'expires_at': '2026-12-09T13:00:00Z'}),
          201,
        );
      }
      if (path == '/api/v3/verify/sms/complete') {
        return http.Response(
          jsonEncode({
            'verified': true,
            'source': 'sms_otp',
            'account': {
              'did': 'did:elix:zp2user',
              'handle': 'bob',
              'custody_class': 'hosted_custody',
              'trust_tier': 1,
              'reputation_tier': 'sms_verified',
            },
          }),
          200,
        );
      }
      if (path == '/api/v3/drafts/handoff') {
        return http.Response(
          jsonEncode({
            'handoff_id': 'dh_p2',
            'status': 'pending_verification',
            'required_tier': 2,
            'qr_payload': 'elix://verify-handoff?handoff_id=dh_p2&tier=2',
          }),
          201,
        );
      }
      if (path == '/api/v3/verify/passport/complete') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['handoff_id'], 'dh_p2');
        return http.Response(
          jsonEncode({
            'verified': true,
            'source': 'passport_nfc',
            'account': {
              'did': 'did:elix:zp2user',
              'handle': 'bob',
              'custody_class': 'hosted_custody',
              'trust_tier': 2,
              'reputation_tier': 'verified_human',
            },
            'published_draft': {'op_id': 'op_auto_pub_1'},
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    final service = V3ThinClientService(
      relayClient: V3RelayClient(baseUrl: 'https://api.elix.cool', client: mockHttp),
      appViewClient: AppViewTimelineClient(baseUrl: 'https://api.elix.cool', client: mockHttp),
      forumHostClient: ForumHostClient(baseUrl: 'https://api.elix.cool', client: mockHttp),
      verificationClient: V3VerificationClient(baseUrl: 'https://api.elix.cool', client: mockHttp),
      integrityService: ClientIntegrityService(adapter: _FakeIntegrity()),
      sessionStore: V3SessionStore(storage: InMemoryV3Store()),
      clientTypeOverride: 'ios',
    );

    await service.registerHostedAccount(
      handle: 'bob',
      authMethod: 'passkey',
      authSubject: 'pk-bob',
    );
    expect(service.trustTier, V3TrustTier.lv0Guest);

    final start = await service.startSmsVerification(phone: '0912345678');
    expect(start.challengeId, 'sms_ch_1');

    final lv1 = await service.completeSmsVerification(
      challengeId: start.challengeId,
      code: '123456',
    );
    expect(lv1.verified, isTrue);
    expect(service.trustTier, V3TrustTier.lv1SmsHuman);

    final handoff = await service.createDraftHandoff(
      boardId: 'board_pol',
      entityType: 'thread',
      requiredTier: 2,
      payload: {'title': 'Policy', 'content': 'Draft'},
      stagingDisclosed: true,
    );
    expect(handoff.handoffId, 'dh_p2');

    final lv2 = await service.completePassportVerification(
      proofEnvelope: {'zk_proof': 'ok'},
      handoffId: handoff.handoffId,
    );
    expect(lv2.publishedDraftOpId, 'op_auto_pub_1');
    expect(service.trustTier, V3TrustTier.lv2StrongHuman);
  });

  testWidgets('V3ThreadDetailScreen filters verified humans and displays distinct Lv.1 / Lv.2 badges', (tester) async {
    final mockHttp = MockClient((request) async {
      if (request.url.path == '/api/v1/thread/thr_1') {
        return http.Response(
          jsonEncode({
            'items': [
              {
                'entity_type': 'post',
                'entity_id': 'r0',
                'author_did': 'did:elix:zg',
                'author_handle': 'guest0',
                'reputation_tier': 'basic',
                'payload': {'content': 'Guest reply'},
              },
              {
                'entity_type': 'post',
                'entity_id': 'r1',
                'author_did': 'did:elix:z1',
                'author_handle': 'sms1',
                'reputation_tier': 'sms_verified',
                'payload': {'content': 'SMS human reply'},
              },
              {
                'entity_type': 'post',
                'entity_id': 'r2',
                'author_did': 'did:elix:z2',
                'author_handle': 'pass2',
                'reputation_tier': 'verified_human',
                'payload': {'content': 'Passport human reply'},
              },
            ],
            'has_more': false,
          }),
          200,
        );
      }
      return http.Response('{}', 200);
    });

    final service = V3ThinClientService(
      relayClient: V3RelayClient(baseUrl: 'https://api.elix.cool', client: mockHttp),
      appViewClient: AppViewTimelineClient(baseUrl: 'https://api.elix.cool', client: mockHttp),
      forumHostClient: ForumHostClient(baseUrl: 'https://api.elix.cool', client: mockHttp),
      verificationClient: V3VerificationClient(baseUrl: 'https://api.elix.cool', client: mockHttp),
      integrityService: ClientIntegrityService(adapter: _FakeIntegrity()),
      sessionStore: V3SessionStore(storage: InMemoryV3Store()),
    );

    const thread = AppViewTimelineItem(
      entityType: 'thread',
      entityId: 'thr_1',
      authorDid: 'did:elix:z2',
      authorHandle: 'pass2',
      authorReputationTier: 'verified_human',
      payload: {'title': 'Topic', 'content': 'Main body'},
    );

    await tester.pumpWidget(
      MaterialApp(
        home: V3ThreadDetailScreen(service: service, thread: thread),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Guest reply'), findsOneWidget);
    expect(find.text('SMS human reply'), findsOneWidget);
    expect(find.text('Passport human reply'), findsOneWidget);
    expect(find.byKey(const Key('v3_badge_lv1')), findsOneWidget);
    expect(find.byKey(const Key('v3_badge_lv2')), findsNWidgets(2));

    // Tap "一鍵只看已驗證真人留言"
    await tester.tap(find.byKey(const Key('v3_thread_verified_humans_only')));
    await tester.pumpAndSettle();

    expect(find.text('Guest reply'), findsNothing);
    expect(find.text('SMS human reply'), findsOneWidget);
    expect(find.text('Passport human reply'), findsOneWidget);
  });

  testWidgets('Public board Audit Log sheet displays transparent reason-coded moderation actions', (tester) async {
    final mockHttp = MockClient((request) async {
      if (request.url.path == '/api/v1/boards/tw-current-affairs/audit-log') {
        return http.Response(
          jsonEncode({
            'board_id': 'tw-current-affairs',
            'actions': [
              {
                'action': 'lock_thread',
                'reason_code': 'spam',
                'target_ref': 'thread:thr_spam_1',
                'inserted_at': '2026-12-09T04:00:00Z',
              },
            ],
          }),
          200,
        );
      }
      return http.Response('{}', 200);
    });

    final service = V3ThinClientService(
      relayClient: V3RelayClient(baseUrl: 'https://api.elix.cool', client: mockHttp),
      appViewClient: AppViewTimelineClient(baseUrl: 'https://api.elix.cool', client: mockHttp),
      forumHostClient: ForumHostClient(baseUrl: 'https://api.elix.cool', client: mockHttp),
      verificationClient: V3VerificationClient(baseUrl: 'https://api.elix.cool', client: mockHttp),
      integrityService: ClientIntegrityService(adapter: _FakeIntegrity()),
      sessionStore: V3SessionStore(storage: InMemoryV3Store()),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () => showV3BoardAuditLogSheet(
                context: context,
                service: service,
                boardId: 'tw-current-affairs',
                boardTitle: '台灣時事',
              ),
              child: const Text('Open Audit'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Audit'));
    await tester.pumpAndSettle();

    expect(find.text('lock_thread · spam'), findsOneWidget);
    expect(find.textContaining('thread:thr_spam_1'), findsOneWidget);
  });
}
