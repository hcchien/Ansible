import 'package:ansible_node/screens/v3_thin_client_shell.dart'
    show verificationLinkTier;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ansible_vc/ansible_vc.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ansible_node/services/app_view_timeline_client.dart';
import 'package:ansible_node/services/client_integrity_service.dart';
import 'package:ansible_node/services/forum_host_client.dart';
import 'package:ansible_node/services/v3_relay_client.dart';
import 'package:ansible_node/services/v3_session_store.dart';
import 'package:ansible_node/services/v3_silent_wallet_store.dart';
import 'package:ansible_node/services/v3_thin_client_service.dart';
import 'package:ansible_node/services/v3_drafts_client.dart';
import 'package:ansible_node/services/v3_draft_recovery.dart';
import 'package:ansible_node/services/v3_verification_client.dart';

const origin = 'https://relay.elix.cool';
const alice = 'did:elix:zalice';
const bob = 'did:elix:zbob';
http.Response jsonResponse(Object data, [int code = 200]) => http.Response(
  jsonEncode(data),
  code,
  headers: const {'content-type': 'application/json; charset=utf-8'},
);
Map<String, dynamic> account(String did, int tier) => {
  'did': did,
  'handle': did == alice ? 'alice' : 'bob',
  'custody_class': 'hosted_custody',
  'trust_tier': tier,
  'verified_attributes': tier == 2 ? ['age_18_plus'] : [],
};
Map<String, dynamic> vc(String did) => {
  'id': 'vc-$did',
  'type': ['VerifiableCredential', 'HumanityCredential'],
  'credentialSubject': {'id': did, 'humanVerified': true},
};

class Integrity implements ClientIntegrityPlatformAdapter {
  @override
  String get platformName => 'ios_app_attest';
  @override
  Future<bool> isSupported() async => true;
  @override
  Future<ClientIntegrityProof> attest({
    required ClientIntegrityChallenge challenge,
  }) async => ClientIntegrityProof(
    platform: platformName,
    challengeId: challenge.challengeId,
    attestationObject: 'proof',
  );
}

class Harness {
  Harness({
    String clientType = 'ios',
    bool? serverDrafts,
    V3DraftRecoveryCrypto? draftRecoveryCrypto,
  }) {
    client = MockClient((request) async {
      requests.add(request);
      final response = await override?.call(request);
      if (response != null) return response;
      switch (request.url.path) {
        case '/api/v1/integrity/challenges':
          return jsonResponse({
            'challenge_id': 'challenge',
            'nonce': 'nonce',
            'platform': 'ios_app_attest',
            'action': 'auth_login',
          });
        case '/api/v3/auth/email/start':
          return jsonResponse({'challenge_id': 'email-challenge'});
        case '/api/v3/auth/email/verify':
          return jsonResponse({
            'account': account(did, tier),
            'session': {
              'session_id': 'session-${++logins}',
              'session_token': 'token-$logins',
              'expires_at': DateTime.now()
                  .toUtc()
                  .add(const Duration(hours: 1))
                  .toIso8601String(),
            },
          });
        case '/api/v3/board-subscriptions':
          return jsonResponse({'board_ids': []});
        case '/api/v3/auth/me':
          return jsonResponse({'account': account(did, tier)});
        case '/api/v3/auth/logout':
          return jsonResponse({});
        case '/api/v3/verify/oauth/start':
          return jsonResponse({
            'provider': 'google',
            'state': 'state',
            'authorize_url': 'https://accounts.google.com/o/oauth2/v2/auth?state=state&redirect_uri=https%3A%2F%2Felix.cool%2Foauth%2Fcallback&response_type=code&code_challenge_method=S256',
            'expires_at': DateTime.now()
                .toUtc()
                .add(const Duration(minutes: 10))
                .toIso8601String(),
          });
        case '/api/v3/verify/oauth/complete':
          tier = 1;
          return jsonResponse({
            'verified': true,
            'source': 'oauth_google',
            'account': account(did, tier),
          });
        case '/api/v3/verify/passport/challenge':
          return jsonResponse({
            'challenge_id': 'passport-challenge',
            'nonce': 'passport-nonce',
            'issuer': 'https://issuer.elix.cool',
            'scope': 'personhood',
            'expires_at': DateTime.now()
                .toUtc()
                .add(const Duration(minutes: 10))
                .toIso8601String(),
          });
        case '/api/v3/verify/passport/complete':
          tier = 2;
          return jsonResponse({
            'verified': true,
            'source': 'passport_nfc',
            'account': account(did, tier),
            'silent_credentials': [vc(did)],
          });
        default:
          if (request.url.path.startsWith('/api/v3/content')) {
            return jsonResponse({
              'accepted': true,
              'publication_id': 'pub-1',
              'sequence': 5,
              'entity_type': 'thread',
              'entity_id': 'thread-1',
              'author_did': did,
              'custody_class': 'hosted_custody',
              'revision': 3,
              'deleted': request.method == 'DELETE',
              'signature': 'server-signature',
              'signature_format': 'elix.publication.v1',
              'public_key_hex': 'public-key',
              'signed_document': {'revision': 3, 'author_did': did},
            });
          }
          return jsonResponse({'items': [], 'boards': []});
      }
    });
    service = V3ThinClientService(
      relayClient: V3RelayClient(baseUrl: origin, client: client),
      appViewClient: AppViewTimelineClient(baseUrl: origin, client: client),
      forumHostClient: ForumHostClient(baseUrl: origin, client: client),
      verificationClient: V3VerificationClient(baseUrl: origin, client: client),
      integrityService: ClientIntegrityService(adapter: Integrity()),
      sessionStore: sessionStore,
      silentWalletStore: wallet,
      clientTypeOverride: clientType,
      draftsClient: serverDrafts == null
          ? null
          : V3DraftsClient(baseUrl: origin, client: client),
      serverDraftsFlagOverride: serverDrafts,
      draftRecoveryCrypto: draftRecoveryCrypto ?? const V3DraftRecoveryCrypto(),
      openExternalUrl: (uri) async {
        opened = uri;
        if (!openedReady.isCompleted) openedReady.complete(uri);
        return true;
      },
    );
  }
  final sessionStore = V3SessionStore(storage: InMemoryV3Store());
  final wallet = V3SilentWalletStore(storage: InMemoryV3Store());
  late MockClient client;
  late V3ThinClientService service;
  Future<http.Response?> Function(http.Request)? override;
  final requests = <http.Request>[];
  String did = alice;
  int tier = 2;
  int logins = 0;
  Uri? opened;
  final openedReady = Completer<Uri>();
  Future<void> login() async {
    await service.verifyEmailAuth(
      email: 'test@example.test',
      challengeId: 'email-challenge',
      code: '123456',
    );
  }

  void dispose() => service.dispose();
}

void main() {
  late Harness h;
  setUp(() => h = Harness());
  tearDown(() => h.dispose());

  test(
    'desktop cannot masquerade as mobile to obtain a bearer session',
    () async {
      final desktop = Harness(clientType: 'web');
      addTearDown(desktop.dispose);
      await expectLater(
        desktop.login(),
        throwsA(
          isA<V3RelayException>().having(
            (e) => e.error,
            'error',
            'native_sign_in_unsupported_platform',
          ),
        ),
      );
      expect(desktop.requests, isEmpty);
      expect(desktop.service.isAuthenticated, isFalse);
    },
  );

  test('board, search and thread reads preserve publication metadata and use Core filters', () async {
    h.override = (request) async => jsonResponse({
      'items': [
        {
          'entity_type': 'thread',
          'entity_id': 'thread-1',
          'author_did': alice,
          'payload': {'title': 'Title'},
          'revision': 4,
          'publication_id': 'pub-4',
          'signature': 'signed',
          'signature_format': 'elix.publication.v1',
          'signed_document': {'revision': 4},
          'public_key_hex': 'key',
          'key_version': 2,
        },
      ],
      'next_cursor': 9,
      'has_more': true,
    });
    final board = await h.service.fetchBoardFeed(
      boardId: 'board',
      minTrustTier: 2,
      sort: 'human_weighted',
    );
    expect(h.requests.last.url.path, '/api/v1/board-feed');
    expect(h.requests.last.url.queryParameters['min_trust_tier'], '2');
    expect(board.items.single.revision, 4);
    expect(board.items.single.signature, 'signed');
    expect(board.items.single.signedDocument!['revision'], 4);
    expect(board.items.single.keyVersion, 2);
    expect(board.nextCursor, 9);
    await h.service.search(query: '中文 & query');
    expect(h.requests.last.url.queryParameters['q'], '中文 & query');
    await h.service.fetchThread('thread/one', minTrustTier: 2);
    expect(h.requests.last.url.queryParameters['min_trust_tier'], '2');
    expect(h.requests.every((r) => r.url.origin == origin), isTrue);
  });

  test(
    'NFC proof flow sends only anonymous proof and binds it to current account',
    () async {
      await h.login();
      final prover = PassportProver();
      final stages = <V3PassportStage>[];
      await h.service.verifyPassport(
        accessData: accessData,
        reader: PassportReader(),
        prover: prover,
        onStage: stages.add,
      );
      expect(prover.binding!.did, alice);
      expect(prover.binding!.nonce, 'passport-nonce');
      final request = h.requests.singleWhere(
        (r) => r.url.path.endsWith('/passport/complete'),
      );
      expect(request.body, isNot(contains('300012345')));
      expect(request.body, isNot(contains('900101')));
      expect(request.body, isNot(contains('local-secret')));
      expect(jsonDecode(request.body)['proof_envelope'], isA<Map>());
      expect(stages, [
        V3PassportStage.scanning,
        V3PassportStage.proving,
        V3PassportStage.submitting,
      ]);
      expect(h.service.trustTier.level, 2);
      expect(await h.service.loadSilentCredentials(), hasLength(1));
    },
  );

  test(
    'switching accounts while NFC proves aborts submission to the new account',
    () async {
      await h.login();
      final prover = PassportProver(blocked: Completer<void>());
      final result = h.service.verifyPassport(
        accessData: accessData,
        reader: PassportReader(),
        prover: prover,
      );
      final rejected = expectLater(
        result,
        throwsA(
          isA<V3RelayException>().having(
            (e) => e.error,
            'error',
            'hosted_session_changed',
          ),
        ),
      );
      await prover.started.future;
      await h.service.logout();
      h.did = bob;
      await h.login();
      prover.blocked!.complete();
      await rejected;
      expect(
        h.requests.where((r) => r.url.path.endsWith('/passport/complete')),
        isEmpty,
      );
      expect(h.service.account!.did, bob);
    },
  );

  test(
    'untrusted chip and dismissed verification do not submit a passport proof',
    () async {
      await h.login();
      final prover = PassportProver();
      await expectLater(
        h.service.verifyPassport(
          accessData: accessData,
          reader: PassportReader(trusted: false),
          prover: prover,
        ),
        throwsA(
          isA<V3RelayException>().having(
            (e) => e.error,
            'error',
            'passport_chip_untrusted',
          ),
        ),
      );
      await expectLater(
        h.service.verifyPassport(
          accessData: accessData,
          reader: PassportReader(),
          prover: prover,
          isCancelled: () => true,
        ),
        throwsA(
          isA<V3RelayException>().having(
            (e) => e.error,
            'error',
            'passport_cancelled',
          ),
        ),
      );
      expect(prover.binding, isNull);
      expect(h.requests.where((r) => r.url.path.contains('/verify/')), isEmpty);
    },
  );

  test('ordinary re-login and expired session reuse server qualifications without VC or NFC', () async {
    await h.login();
    await h.wallet.saveCredentials(
      [vc(alice)],
      coreOrigin: origin,
      accountDid: alice,
    );
    final session = h.service.session!;
    await h.sessionStore.save(
      V3SessionState(
        sessionId: session.sessionId,
        sessionToken: session.sessionToken,
        account: session.account,
        expiresAt: DateTime.now().subtract(const Duration(seconds: 1)),
      ),
    );
    await h.service.restoreSession();
    expect(h.service.isAuthenticated, isFalse);
    await h.login();
    await h.service.createThread(
      boardId: 'board',
      title: 'Title',
      content: 'Body',
    );
    expect(h.service.account!.trustTier.level, 2);
    expect(await h.service.loadSilentCredentials(), hasLength(1));
    expect(h.requests.where((r) => r.url.path.contains('/verify/')), isEmpty);
    expect(h.requests.where((r) => r.url.path.contains('/ops')), isEmpty);
  });

  test('CRUD retains publication signature/version and sends optimistic revision on edit/delete', () async {
    await h.login();
    final receipt = await h.service.updateContent(
      entityType: 'thread',
      entityId: 'thread-1',
      expectedRevision: 2,
      payload: {'content': 'Changed'},
    );
    expect(receipt.revision, 3);
    expect(receipt.signature, 'server-signature');
    expect(receipt.signedDocument['revision'], 3);
    final patch = h.requests.last;
    expect(patch.method, 'PATCH');
    expect(jsonDecode(patch.body)['expected_revision'], 2);
    expect(jsonDecode(patch.body).containsKey('signature'), isFalse);
    final deleted = await h.service.deleteContent(
      entityType: 'thread',
      entityId: 'thread-1',
      expectedRevision: 3,
    );
    expect(deleted.deleted, isTrue);
    expect(h.requests.last.method, 'DELETE');
  });

  test('conflicts are surfaced without retry', () async {
    await h.login();
    h.override = (r) async => r.method == 'PATCH'
        ? jsonResponse({'error': 'revision_conflict'}, 409)
        : null;
    await expectLater(
      h.service.updateContent(
        entityType: 'thread',
        entityId: 'thread-1',
        expectedRevision: 1,
        payload: {},
      ),
      throwsA(
        isA<V3RelayException>().having(
          (e) => e.error,
          'reason',
          'revision_conflict',
        ),
      ),
    );
    expect(h.requests.where((r) => r.method == 'PATCH'), hasLength(1));
  });

  test('expired qualification refreshes the account but does not retry or start NFC', () async {
    await h.login();
    h.override = (r) async {
      if (r.url.path == '/api/v3/content') {
        h.tier = 0;
        return jsonResponse({
          'error': 'posting_requires_tier',
          'reason_code': 'qualification_expired',
        }, 403);
      }
      return null;
    };
    await expectLater(
      h.service.createReply(
        boardId: 'board',
        threadId: 'thread',
        content: 'Reply',
      ),
      throwsA(isA<V3RelayException>()),
    );
    expect(h.service.isAuthenticated, isTrue);
    expect(h.service.trustTier.level, 0);
    expect(
      h.requests.where((r) => r.url.path == '/api/v3/content'),
      hasLength(1),
    );
    expect(h.requests.where((r) => r.url.path.contains('/verify/')), isEmpty);
  });

  test(
    'invalid hosted session clears token but retains account wallet',
    () async {
      await h.login();
      await h.wallet.saveCredentials(
        [vc(alice)],
        coreOrigin: origin,
        accountDid: alice,
      );
      h.override = (r) async => r.url.path == '/api/v3/content'
          ? jsonResponse({'error': 'invalid_hosted_session'}, 401)
          : null;
      await expectLater(
        h.service.publishContent(
          entityType: 'murmur',
          payload: {'content': 'Hi'},
        ),
        throwsA(isA<V3RelayException>()),
      );
      expect(h.service.isAuthenticated, isFalse);
      expect(await h.sessionStore.load(), isNull);
      expect(
        await h.wallet.loadAll(coreOrigin: origin, accountDid: alice),
        hasLength(1),
      );
    },
  );

  test('incorrect OTP is not a session failure', () async {
    await h.login();
    h.override = (r) async => r.url.path == '/api/v3/verify/sms/complete'
        ? jsonResponse({'error': 'invalid_code'}, 401)
        : null;
    await expectLater(
      h.service.completeSmsVerification(challengeId: 'otp', code: '000000'),
      throwsA(isA<V3RelayException>()),
    );
    expect(h.service.isAuthenticated, isTrue);
  });

  test(
    'wallet and session cannot cross account or Core origin boundaries',
    () async {
      await h.login();
      await h.wallet.saveCredentials(
        [vc(alice)],
        coreOrigin: origin,
        accountDid: alice,
      );
      await h.service.logout();
      h.did = bob;
      await h.login();
      expect(await h.service.loadSilentCredentials(), isEmpty);
      expect(
        await h.wallet.loadAll(
          coreOrigin: 'https://other-relay.example.com',
          accountDid: alice,
        ),
        isEmpty,
      );
      final memory = InMemoryV3Store();
      final prod = V3SessionStore(storage: memory, coreOrigin: origin);
      final dev = V3SessionStore(
        storage: memory,
        coreOrigin: 'https://other-relay.example.com',
      );
      await prod.save(h.service.session!);
      expect(await dev.load(), isNull);
      await expectLater(
        h.wallet.saveCredentials(
          [vc(alice)],
          coreOrigin: origin,
          accountDid: bob,
        ),
        throwsFormatException,
      );
    },
  );

  test('wallet refuses raw identity fields without storing them', () async {
    final bad = vc(alice);
    (bad['credentialSubject'] as Map)['dateOfBirth'] = '2000-01-01';
    await expectLater(
      h.wallet.saveCredentials([bad], coreOrigin: origin, accountDid: alice),
      throwsFormatException,
    );
    expect(
      await h.wallet.loadAll(coreOrigin: origin, accountDid: alice),
      isEmpty,
    );
  });

  test('late old-session 401 cannot sign out a newer login', () async {
    await h.login();
    final response = Completer<http.Response>();
    h.override = (r) async =>
        r.url.path == '/api/v3/auth/me' ? response.future : null;
    final refresh = h.service.refreshAccount();
    await Future<void>.delayed(Duration.zero);
    await h.login();
    response.complete(jsonResponse({'error': 'invalid_hosted_session'}, 401));
    await refresh;
    expect(h.service.session!.sessionToken, 'token-2');
  });

  test('late pre-verification refresh cannot replace newly verified qualifications', () async {
    h.tier = 0;
    await h.login();
    final response = Completer<http.Response>();
    h.override = (r) async =>
        r.url.path == '/api/v3/auth/me' ? response.future : null;
    final refresh = h.service.refreshAccount();
    await Future<void>.delayed(Duration.zero);
    await h.service.completePassportVerification(
      proofEnvelope: {'proof': 'opaque'},
    );
    response.complete(jsonResponse({'account': account(alice, 0)}));
    await refresh;
    expect(h.service.trustTier.level, 2);
  });

  test(
    'verification links accept only a level, never draft or account data',
    () {
      for (final tier in [1, 2]) {
        final uri = Uri.parse('elix://verify-account?tier=$tier');
        expect(verificationLinkTier(uri), tier);
        expect(verificationLinkTier(Uri.parse('$uri&tier=1')), isNull);
        expect(verificationLinkTier(Uri.parse('$uri&handoff_id=old')), isNull);
        expect(verificationLinkTier(uri.replace(scheme: 'https')), isNull);
      }
      expect(
        verificationLinkTier(
          Uri.parse('elix://verify-handoff?handoff_id=old&tier=2'),
        ),
        isNull,
      );
    },
  );

  test('OAuth verification never sends a draft or publishes', () async {
    h.tier = 0;
    await h.login();
    await h.service.launchOAuthVerification(provider: 'google');
    await h.service.handleOAuthCallback(
      Uri.parse('elix://oauth/callback?code=x&state=state'),
    );
    final request = h.requests.singleWhere(
      (r) => r.url.path.endsWith('/oauth/complete'),
    );
    expect(jsonDecode(request.body), isNot(contains('handoff_id')));
    expect(
      h.requests.where(
        (r) =>
            r.url.path.contains('/drafts/') || r.url.path == '/api/v3/content',
      ),
      isEmpty,
    );
  });

  test('OAuth launches HTTPS provider and binds one callback to active session/state', () async {
    h.tier = 0;
    await h.login();
    await h.service.launchOAuthVerification(provider: 'google');
    expect(h.opened!.origin, 'https://elix.cool');
    expect(h.opened!.path, '/oauth/native');
    expect(h.opened!.fragment, isNot(contains('token-')));
    await expectLater(
      h.service.handleOAuthCallback(
        Uri.parse('elix://oauth/callback?code=x&state=wrong'),
      ),
      throwsA(isA<V3RelayException>()),
    );
    expect(
      h.requests.where((r) => r.url.path.endsWith('/oauth/complete')),
      isEmpty,
    );
    expect(
      await h.service.handleOAuthCallback(
        Uri.parse('elix://oauth/callback?code=x&state=state'),
      ),
      isTrue,
    );
    expect(h.service.trustTier.level, 1);
    await expectLater(
      h.service.handleOAuthCallback(
        Uri.parse('elix://oauth/callback?code=x&state=state'),
      ),
      throwsA(isA<V3RelayException>()),
    );
    expect(
      h.requests.where((r) => r.url.path.endsWith('/oauth/complete')),
      hasLength(1),
    );
  });

  test('OAuth callback after logout cannot affect another account', () async {
    await h.login();
    await h.service.launchOAuthVerification(provider: 'google');
    await h.service.logout();
    h.did = bob;
    await h.login();
    await expectLater(
      h.service.handleOAuthCallback(
        Uri.parse('elix://oauth/callback?code=x&state=state'),
      ),
      throwsA(isA<V3RelayException>()),
    );
    expect(h.service.account!.did, bob);
    expect(
      h.requests.where((r) => r.url.path.endsWith('/oauth/complete')),
      isEmpty,
    );
  });

  test('human-only filter is requested from Core at tier 2', () async {
    await h.service.fetchExploreFeed(sort: 'human_weighted', minTrustTier: 2);
    expect(h.requests.last.url.queryParameters['min_trust_tier'], '2');
    expect(h.requests.last.url.queryParameters['sort'], 'human_weighted');
    expect(h.requests.last.headers.containsKey('authorization'), isFalse);
  });

  test('gateway HTML failure remains a typed error', () async {
    await h.login();
    h.override = (r) async => r.url.path == '/api/v3/content'
        ? http.Response('<html>Unavailable</html>', 503)
        : null;
    await expectLater(
      h.service.publishContent(
        entityType: 'murmur',
        payload: {'content': 'hi'},
      ),
      throwsA(
        isA<V3RelayException>().having((e) => e.statusCode, 'status', 503),
      ),
    );
    expect(h.service.isAuthenticated, isTrue);
  });
}

const accessData = PassportAccessData(
  documentNumber: '300012345',
  dateOfBirth: '900101',
  dateOfExpiry: '320101',
);

class PassportReader implements NfcPassportReader {
  PassportReader({this.trusted = true});
  final bool trusted;
  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<void> cancel() async {}
  @override
  Future<void> scan({
    required PassportAccessData accessData,
    required void Function(PassportData) onPassportRead,
    required void Function(String) onError,
  }) async {
    onPassportRead(
      PassportData(
        documentNumber: accessData.documentNumber,
        dateOfBirth: accessData.dateOfBirth,
        dateOfExpiry: accessData.dateOfExpiry,
        nationality: 'TWN',
        dg1Bytes: [1],
        sodBytes: [2],
        passportSecret: 'local-secret',
        sodSignatureVerified: trusted,
        dataGroupHashesVerified: trusted,
        countrySigningCertificateVerified: trusted,
      ),
    );
  }
}

class PassportProver implements ZkpProver {
  PassportProver({this.blocked});
  final Completer<void>? blocked;
  final started = Completer<void>();
  ZkpChallengeBinding? binding;
  @override
  Future<ZkpProof> prove({
    required PassportData passport,
    required ZkpChallengeBinding challenge,
  }) async {
    binding = challenge;
    started.complete();
    if (blocked != null) await blocked!.future;
    return const ZkpProof(
      backend: 'test',
      proofHex: '{"proofs":[{"proof":"anonymous-proof"}]}',
      nullifierHex: '',
      vkHash: 'hash',
      nationalIdHash: '',
      passportNumberHash: '',
    );
  }
}
