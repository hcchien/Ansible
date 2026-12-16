import 'package:shared_preferences/shared_preferences.dart';
import 'package:ansible_node/services/terms_acceptance_store.dart';

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ansible_node/screens/v3_public_composer.dart';
import 'package:ansible_node/screens/v3_verification_widgets.dart';
import 'package:ansible_node/services/v3_thin_client_service.dart';

import 'v3_native_lifecycle_test.dart' as fixture;

void main() {
  setUp(
    () => SharedPreferences.setMockInitialValues({
      TermsAcceptanceStore.preferenceKey: TermsAcceptanceStore.currentVersion,
    }),
  );
  late fixture.Harness h;
  setUp(() {
    h = fixture.Harness();
    h.tier = 0;
  });
  tearDown(() => h.dispose());
  testWidgets(
    'native OAuth sheet updates in place and permits verification after expiry',
    (tester) async {
      await tester.runAsync(h.login);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showV3HumanVerificationWizard(
                  context: context,
                  service: h.service,
                ),
                child: const Text('Verify'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Verify'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('v3_verify_phone_input')), findsNothing);
      final google = find.byKey(const Key('v3_verify_oauth_google_button'));
      await tester.ensureVisible(google);
      await tester.runAsync(() async {
        await tester.tap(google);
        await h.openedReady.future;
      });
      await tester.pumpAndSettle();
      expect(h.opened!.path, '/oauth/native');
      await tester.runAsync(
        () => h.service.handleOAuthCallback(
          Uri.parse('elix://oauth/callback?state=state&code=one-use'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('v3_oauth_verified')), findsOneWidget);
      expect(google, findsNothing);
      expect(
        find.byKey(const Key('v3_verify_oauth_github_button')),
        findsNothing,
      );
      h.tier = 0;
      await tester.runAsync(h.service.refreshAccount);
      await tester.pumpAndSettle();
      expect(google, findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  for (final type in ['murmur', 'note', 'thread']) {
    testWidgets('$type composer sends actual text and public content type', (
      tester,
    ) async {
      await tester.runAsync(h.login);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: V3PublicComposer(
              service: h.service,
              boards: const [
                {'hosted_board_id': 'general', 'title': 'General'},
              ],
            ),
          ),
        ),
      );
      if (type != 'murmur') {
        await tester.tap(find.text(type == 'note' ? 'Note' : '看板'));
        await tester.pumpAndSettle();
      }
      if (type != 'murmur') {
        await tester.enterText(
          find.byKey(const Key('v3_compose_title')),
          'A title',
        );
      }
      await tester.enterText(
        find.byKey(const Key('v3_compose_content')),
        'Actual public text',
      );
      await tester.ensureVisible(find.byKey(const Key('v3_compose_submit')));
      await tester.tap(find.byKey(const Key('v3_compose_submit')));
      await tester.pumpAndSettle();
      expect(h.requests.where((r) => r.url.path == '/api/v3/content'), isEmpty);
      await tester.ensureVisible(find.byKey(const Key('v3_compose_submit')));
      await tester.tap(find.byKey(const Key('v3_compose_submit')));
      await tester.pumpAndSettle();
      final request = h.requests.singleWhere(
        (r) => r.url.path == '/api/v3/content',
      );
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['entity_type'], type);
      expect(body['payload']['content'], 'Actual public text');
      if (type == 'thread') {
        expect(body['payload']['boardId'], 'general');
      } else {
        expect(body['payload']['visibility'], 'public');
        expect(body['payload'].containsKey('boardId'), isFalse);
      }
      expect(tester.takeException(), isNull);
    });
  }
  test(
    'restart restores only pending metadata bound to the same session',
    () async {
      await h.login();
      await h.service.launchOAuthVerification(provider: 'google');
      final stored = await h.sessionStore.loadOAuthPending();
      expect(stored!.containsKey('code'), isFalse);
      expect(stored.containsKey('token'), isFalse);
      final restarted = V3ThinClientService(
        relayClient: h.service.relayClient,
        appViewClient: h.service.appViewClient,
        integrityService: h.service.integrityService,
        sessionStore: h.sessionStore,
        verificationClient: h.service.verificationClient,
        clientTypeOverride: 'ios',
      );
      await restarted.restoreSession();
      expect(
        await restarted.handleOAuthCallback(
          Uri.parse('elix://oauth/callback?state=state&code=after-restart'),
        ),
        isTrue,
      );
      expect(restarted.trustTier.level, 1);
      expect(await h.sessionStore.loadOAuthPending(), isNull);
      restarted.dispose();
    },
  );
  test('cancel clears pending state and retry binds a fresh flow', () async {
    await h.login();
    await h.service.launchOAuthVerification(provider: 'google');
    await expectLater(
      h.service.handleOAuthCallback(
        Uri.parse('elix://oauth/callback?state=state&error=access_denied'),
      ),
      throwsException,
    );
    expect(await h.sessionStore.loadOAuthPending(), isNull);
    await h.service.launchOAuthVerification(provider: 'google');
    expect(
      await h.service.handleOAuthCallback(
        Uri.parse('elix://oauth/callback?state=state&code=retry'),
      ),
      isTrue,
    );
  });
}
