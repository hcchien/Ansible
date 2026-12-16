import 'package:shared_preferences/shared_preferences.dart';
import 'package:ansible_node/services/terms_acceptance_store.dart';

import 'dart:convert';

import 'package:ansible_domain/ansible_domain.dart';
import 'package:ansible_vc/ansible_vc.dart';
import 'package:ansible_node/screens/v3_verification_widgets.dart';
import 'package:ansible_node/services/app_view_timeline_client.dart';
import 'package:ansible_node/services/client_integrity_service.dart';
import 'package:ansible_node/services/forum_host_client.dart';
import 'package:ansible_node/services/sync_capability_service.dart';
import 'package:ansible_node/services/v3_relay_client.dart';
import 'package:ansible_node/services/v3_session_store.dart';
import 'package:ansible_node/services/v3_silent_wallet_store.dart';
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
  setUp(
    () => SharedPreferences.setMockInitialValues({
      TermsAcceptanceStore.preferenceKey: TermsAcceptanceStore.currentVersion,
    }),
  );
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
      if (path == '/api/v3/auth/email/verify') {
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
          jsonEncode({
            'challenge_id': 'sms_ch_1',
            'expires_at': '2026-12-09T13:00:00Z',
          }),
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
      relayClient: V3RelayClient(
        baseUrl: 'https://api.elix.cool',
        client: mockHttp,
      ),
      appViewClient: AppViewTimelineClient(
        baseUrl: 'https://api.elix.cool',
        client: mockHttp,
      ),
      forumHostClient: ForumHostClient(
        baseUrl: 'https://api.elix.cool',
        client: mockHttp,
      ),
      verificationClient: V3VerificationClient(
        baseUrl: 'https://api.elix.cool',
        client: mockHttp,
      ),
      integrityService: ClientIntegrityService(adapter: _FakeIntegrity()),
      sessionStore: V3SessionStore(storage: InMemoryV3Store()),
      clientTypeOverride: 'ios',
    );

    await service.verifyEmailAuth(
      email: 'bob@example.test',
      challengeId: 'email-challenge',
      code: '123456',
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

  testWidgets(
    'V3ThreadDetailScreen filters verified humans and displays distinct Lv.1 / Lv.2 badges',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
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
        relayClient: V3RelayClient(
          baseUrl: 'https://api.elix.cool',
          client: mockHttp,
        ),
        appViewClient: AppViewTimelineClient(
          baseUrl: 'https://api.elix.cool',
          client: mockHttp,
        ),
        forumHostClient: ForumHostClient(
          baseUrl: 'https://api.elix.cool',
          client: mockHttp,
        ),
        verificationClient: V3VerificationClient(
          baseUrl: 'https://api.elix.cool',
          client: mockHttp,
        ),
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
      expect(find.text('SMS human reply'), findsNothing);
      expect(find.text('Passport human reply'), findsOneWidget);
    },
  );

  testWidgets(
    'Public board Audit Log sheet displays transparent reason-coded moderation actions',
    (tester) async {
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
        relayClient: V3RelayClient(
          baseUrl: 'https://api.elix.cool',
          client: mockHttp,
        ),
        appViewClient: AppViewTimelineClient(
          baseUrl: 'https://api.elix.cool',
          client: mockHttp,
        ),
        forumHostClient: ForumHostClient(
          baseUrl: 'https://api.elix.cool',
          client: mockHttp,
        ),
        verificationClient: V3VerificationClient(
          baseUrl: 'https://api.elix.cool',
          client: mockHttp,
        ),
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
    },
  );

  test('V3.1 Passkey auth, OAuth Lv.1, and Passport Lv.2 account-scoped Silent Wallet retention', () async {
    final mockHttp = MockClient((request) async {
      final path = request.url.path;
      if (path == '/api/v1/integrity/challenges') {
        return http.Response(
          jsonEncode({'challenge_id': 'c1', 'nonce': 'n1'}),
          201,
        );
      }
      if (path == '/api/v3/auth/passkey/register/options') {
        return http.Response(
          jsonEncode({
            'challenge_id': 'v3pk_reg_1',
            'publicKey': {
              'challenge': 'Y2hhbGxlbmdl',
              'rp': {'id': 'elix.cool', 'name': 'Elix'},
              'authenticatorSelection': {
                'residentKey': 'preferred',
                'userVerification': 'preferred',
              },
            },
          }),
          200,
        );
      }
      if (path == '/api/v3/auth/passkey/register/verify') {
        return http.Response(
          jsonEncode({
            'account': {
              'did': 'did:elix:zpk_v31',
              'handle': 'pk_bob',
              'custody_class': 'hosted_custody',
              'trust_tier': 0,
              'verified_attributes': [],
            },
            'session': {
              'session_id': 's_pk_1',
              'session_token': 'tok_pk_1',
              'integrity_platform': 'ios_app_attest',
            },
          }),
          201,
        );
      }
      if (path == '/api/v3/verify/oauth/start') {
        return http.Response(
          jsonEncode({
            'provider': 'google',
            'state': 'st_g_1',
            'authorize_url': 'https://accounts.google.com/o/oauth2/v2/auth?state=st_g_1&redirect_uri=https%3A%2F%2Felix.cool%2Foauth%2Fcallback&response_type=code&code_challenge_method=S256',
            'expires_at': DateTime.now()
                .toUtc()
                .add(const Duration(minutes: 10))
                .toIso8601String(),
          }),
          201,
        );
      }
      if (path == '/api/v3/verify/oauth/complete') {
        return http.Response(
          jsonEncode({
            'verified': true,
            'source': 'oauth_google',
            'account': {
              'did': 'did:elix:zpk_v31',
              'handle': 'pk_bob',
              'custody_class': 'hosted_custody',
              'trust_tier': 1,
              'verified_attributes': [],
            },
          }),
          200,
        );
      }
      if (path == '/api/v3/verify/passport/complete') {
        return http.Response(
          jsonEncode({
            'verified': true,
            'source': 'passport_nfc',
            'verified_attributes': ['twn_citizen', 'age_18_plus'],
            'silent_credentials': [
              {
                'type': ['VerifiableCredential', 'HumanityCredential'],
                'credentialSubject': {
                  'id': 'did:elix:zpk_v31',
                  'humanVerified': true,
                },
              },
              {
                'type': ['VerifiableCredential', 'NationalityCredential'],
                'credentialSubject': {
                  'id': 'did:elix:zpk_v31',
                  'nationality': 'TWN',
                },
              },
            ],
            'account': {
              'did': 'did:elix:zpk_v31',
              'handle': 'pk_bob',
              'custody_class': 'hosted_custody',
              'trust_tier': 2,
              'verified_attributes': ['twn_citizen', 'age_18_plus'],
            },
          }),
          200,
        );
      }
      return http.Response('{}', 200);
    });

    final silentStore = V3SilentWalletStore(storage: InMemoryV3Store());
    final service = V3ThinClientService(
      relayClient: V3RelayClient(
        baseUrl: 'https://api.elix.cool',
        client: mockHttp,
      ),
      appViewClient: AppViewTimelineClient(
        baseUrl: 'https://api.elix.cool',
        client: mockHttp,
      ),
      forumHostClient: ForumHostClient(
        baseUrl: 'https://api.elix.cool',
        client: mockHttp,
      ),
      verificationClient: V3VerificationClient(
        baseUrl: 'https://api.elix.cool',
        client: mockHttp,
      ),
      integrityService: ClientIntegrityService(adapter: _FakeIntegrity()),
      sessionStore: V3SessionStore(storage: InMemoryV3Store()),
      webAuthnPlatform: _FakeWebAuthnPlatform(),
      silentWalletStore: silentStore,
      clientTypeOverride: 'ios',
    );

    // 1. Register via Passkey (FaceID / Hybrid QR)
    final session = await service.registerWithPasskey(handle: 'pk_bob');
    expect(session.account.did, 'did:elix:zpk_v31');
    expect(service.trustTier, V3TrustTier.lv0Guest);

    // 2. Upgrade to Lv.1 via Google OAuth ($0)
    final oauthStart = await service.startOAuthVerification(
      provider: 'google',
      redirectUri: V3ThinClientService.oauthRedirectUri,
    );
    expect(oauthStart.state, 'st_g_1');
    final oauthRes = await service.completeOAuthVerification(
      provider: 'google',
      code: 'code-1',
      state: 'st_g_1',
    );
    expect(oauthRes.source, 'oauth_google');
    expect(service.trustTier, V3TrustTier.lv1SmsHuman);

    // 3. Upgrade to Lv.2 via Passport NFC -> saves Silent Wallet VCs + attributes
    final passRes = await service.completePassportVerification(
      proofEnvelope: const {'proof_type': 'zkpassport', 'nationality': 'TWN'},
    );
    expect(
      passRes.verifiedAttributes,
      containsAll(['twn_citizen', 'age_18_plus']),
    );
    expect(service.account?.hasAttribute('twn_citizen'), isTrue);
    expect(service.account?.hasAttribute('age_18_plus'), isTrue);

    final storedVcs = await service.loadSilentCredentials();
    expect(storedVcs.length, 2);
    expect(storedVcs.last['type'], contains('NationalityCredential'));
    await service.logout();
    expect(await service.loadSilentCredentials(), isEmpty);
    expect(
      await silentStore.loadAll(
        coreOrigin: 'https://api.elix.cool',
        accountDid: 'did:elix:zpk_v31',
      ),
      hasLength(2),
    );
  });

  testWidgets(
    'Lv.2 Passport NFC wizard executes real MRZ + NFC + single-use challenge + ZkpProver pipeline',
    (tester) async {
      Map<String, dynamic>? capturedPassportPayload;
      final mockHttp = MockClient((request) async {
        final path = request.url.path;
        if (path == '/api/v1/integrity/challenges') {
          return http.Response(
            jsonEncode({'challenge_id': 'c1', 'nonce': 'n1'}),
            201,
          );
        }
        if (path == '/api/v3/auth/passkey/register/options') {
          return http.Response(
            jsonEncode({
              'challenge_id': 'v3pk_1',
              'publicKey': {
                'challenge': 'Y2hhbA',
                'authenticatorSelection': {'residentKey': 'preferred'},
              },
            }),
            200,
          );
        }
        if (path == '/api/v3/auth/passkey/register/verify') {
          return http.Response(
            jsonEncode({
              'account': {
                'did': 'did:elix:znfc_real',
                'handle': 'nfc_real',
                'custody_class': 'hosted_custody',
                'trust_tier': 0,
              },
              'session': {'session_id': 's1', 'session_token': 'tok_nfc'},
            }),
            201,
          );
        }
        if (path == '/api/v3/verify/passport/challenge') {
          return http.Response(
            jsonEncode({
              'challenge_id': 'pch_99',
              'nonce': 'nonce_99',
              'issuer': 'https://issuer.elix.cool',
              'scope': 'elix-passport-personhood-v1',
              'circuit_version': '0.20.0',
              'expires_at': DateTime.now()
                  .toUtc()
                  .add(const Duration(minutes: 15))
                  .toIso8601String(),
            }),
            201,
          );
        }
        if (path == '/api/v3/verify/passport/complete') {
          capturedPassportPayload = Map<String, dynamic>.from(
            jsonDecode(request.body) as Map,
          );
          return http.Response(
            jsonEncode({
              'verified': true,
              'source': 'passport_nfc',
              'verified_attributes': ['twn_citizen', 'age_18_plus'],
              'silent_credentials': [
                {
                  'type': ['VerifiableCredential', 'HumanityCredential'],
                  'credentialSubject': {
                    'id': 'did:elix:znfc_real',
                    'humanVerified': true,
                  },
                },
              ],
              'account': {
                'did': 'did:elix:znfc_real',
                'handle': 'nfc_real',
                'custody_class': 'hosted_custody',
                'trust_tier': 2,
                'verified_attributes': ['twn_citizen', 'age_18_plus'],
              },
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });

      final silentStore = V3SilentWalletStore(storage: InMemoryV3Store());
      final service = V3ThinClientService(
        relayClient: V3RelayClient(
          baseUrl: 'https://api.elix.cool',
          client: mockHttp,
        ),
        appViewClient: AppViewTimelineClient(
          baseUrl: 'https://api.elix.cool',
          client: mockHttp,
        ),
        forumHostClient: ForumHostClient(
          baseUrl: 'https://api.elix.cool',
          client: mockHttp,
        ),
        verificationClient: V3VerificationClient(
          baseUrl: 'https://api.elix.cool',
          client: mockHttp,
        ),
        integrityService: ClientIntegrityService(adapter: _FakeIntegrity()),
        sessionStore: V3SessionStore(storage: InMemoryV3Store()),
        webAuthnPlatform: _FakeWebAuthnPlatform(),
        silentWalletStore: silentStore,
        clientTypeOverride: 'ios',
      );
      await service.registerWithPasskey(handle: 'nfc_real');

      bool? wizardResult;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  wizardResult = await showV3HumanVerificationWizard(
                    context: context,
                    service: service,
                    initialTier: 2,
                    passportReader: _FakeNfcPassportReader(),
                    passportZkpProver: _FakeZkpProver(),
                  );
                },
                child: const Text('Verify Lv2'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Verify Lv2'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('v3_passport_doc_number_input')),
        '300012345',
      );
      await tester.enterText(
        find.byKey(const Key('v3_passport_dob_input')),
        '900101',
      );
      await tester.enterText(
        find.byKey(const Key('v3_passport_expiry_input')),
        '320101',
      );
      await tester.tap(find.byKey(const Key('v3_verify_passport_button')));
      await tester.pumpAndSettle();

      expect(wizardResult, isTrue);
      expect(service.trustTier, V3TrustTier.lv2StrongHuman);
      expect(capturedPassportPayload, isNotNull);
      final env =
          capturedPassportPayload!['proof_envelope'] as Map<String, dynamic>;
      expect(env['challenge_id'], 'pch_99');
      expect(env['challenge_nonce'], 'nonce_99');
      expect(env['nationality'], 'TWN');
      expect(env['circuit_version'], ZkpProof.kCircuitVersion);
      expect((await service.loadSilentCredentials()).length, 1);
    },
  );
}

class _FakeNfcPassportReader implements NfcPassportReader {
  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<void> cancel() async {}

  @override
  Future<void> scan({
    required PassportAccessData accessData,
    required void Function(PassportData data) onPassportRead,
    required void Function(String message) onError,
  }) async {
    onPassportRead(
      const PassportData(
        documentNumber: '300012345',
        dateOfBirth: '900101',
        dateOfExpiry: '320101',
        nationality: 'TWN',
        dg1Bytes: [0x61],
        sodBytes: [0x77],
        passportSecret: 'local-only',
        sodSignatureVerified: true,
        dataGroupHashesVerified: true,
        countrySigningCertificateVerified: true,
      ),
    );
  }
}

class _FakeZkpProver implements ZkpProver {
  @override
  Future<ZkpProof> prove({
    required PassportData passport,
    required ZkpChallengeBinding challenge,
  }) async {
    return ZkpProof(
      backend: 'zkpassport-test',
      proofHex: jsonEncode({
        'proofs': [
          {'name': 'outer', 'proof': '0xabc'},
        ],
        'query_result': {
          'nationality': {
            'disclose': {'result': passport.nationality},
          },
          'age': {
            'gte': {'expected': 18, 'result': true},
          },
        },
      }),
      nullifierHex: '00' * 32,
      vkHash: 'deadbeef',
      nationalIdHash: '11' * 32,
      passportNumberHash: '22' * 32,
    );
  }
}

class _FakeWebAuthnPlatform implements WebAuthnPlatform {
  @override
  Future<Map<String, dynamic>> register(Map<String, dynamic> options) async {
    expect(
      (options['authenticatorSelection'] as Map).containsKey(
        'authenticatorAttachment',
      ),
      isFalse,
    );
    return {
      'id': 'Y3JlZF8x',
      'rawId': 'Y3JlZF8x',
      'type': 'public-key',
      'response': {
        'attestationObject': 'YXR0',
        'clientDataJSON': 'Y2Q',
        'transports': ['hybrid', 'internal'],
      },
    };
  }

  @override
  Future<Map<String, dynamic>> authenticate(
    Map<String, dynamic> options,
  ) async {
    return {
      'id': 'Y3JlZF8x',
      'rawId': 'Y3JlZF8x',
      'type': 'public-key',
      'response': {
        'authenticatorData': 'YXV0aA',
        'clientDataJSON': 'Y2Q',
        'signature': 'c2ln',
      },
    };
  }
}
