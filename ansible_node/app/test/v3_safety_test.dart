import 'dart:async';
import 'dart:convert';

import 'package:ansible_domain/ansible_domain.dart';
import 'package:ansible_node/screens/v3_editorial_widgets.dart';
import 'package:ansible_node/screens/v3_verification_widgets.dart';
import 'package:ansible_node/screens/v3_safety_screen.dart';
import 'package:ansible_node/screens/v3_thin_client_shell.dart';
import 'package:ansible_node/services/v3_safety_state.dart';
import 'package:ansible_node/services/external_url_launcher.dart';
import 'package:ansible_node/services/v3_session_store.dart';
import 'package:ansible_node/services/terms_acceptance_store.dart';
import 'package:ansible_node/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'v3_native_lifecycle_test.dart' as fixture;

const target = AppViewTimelineItem(
  entityType: 'note',
  entityId: 'bad-note',
  authorDid: fixture.bob,
  authorHandle: 'bob',
  payload: {'content': 'Reported post'},
);
Widget app(Widget home) => MaterialApp(
  locale: const Locale('en'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: home,
);
Map<String, dynamic> targetJson(String id, String type, String text) => {
  'entity_type': type,
  'entity_id': id,
  'author_did': fixture.bob,
  'author_handle': 'bob',
  'payload': {'content': text},
};

class _UnavailableBrowser implements ExternalUrlLauncher {
  Uri? requested;

  @override
  Future<bool> open(Uri url) async {
    requested = url;
    return false;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('guests reach support and privacy without entering auth', (
    tester,
  ) async {
    final h = fixture.Harness();
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      V3ThinClientApp(service: h.service, locale: const Locale('en')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('v3_nav_3')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('v3_safety_settings')));
    await tester.pumpAndSettle();
    expect(find.text('support@reviz.tw'), findsOneWidget);
    expect(find.byKey(const Key('v3_safety_privacy')), findsOneWidget);
    expect(
      h.requests.where((r) => r.url.path.startsWith('/api/v3/auth/')),
      isEmpty,
    );
    await tester.pumpWidget(const SizedBox());
    h.dispose();
  });

  testWidgets('support links have copyable fallbacks without a browser', (
    tester,
  ) async {
    final h = fixture.Harness();
    final browser = _UnavailableBrowser();
    await tester.pumpWidget(
      app(V3SafetyScreen(service: h.service, launcher: browser)),
    );
    for (final path in ['support', 'privacy']) {
      await tester.tap(find.byKey(Key('v3_safety_$path')));
      await tester.pumpAndSettle();
      expect(browser.requested?.path, '/$path');
      expect(find.text(browser.requested.toString()), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
    }
    await tester.pumpWidget(const SizedBox());
    h.dispose();
  });

  testWidgets(
    'V3 auth requires unchecked terms before registration or login; cancel preserves public reading',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final h = fixture.Harness();
      await tester.pumpWidget(
        V3ThinClientApp(service: h.service, locale: const Locale('en')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('v3_signin_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('v3_auth_handle_input')), findsNothing);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const Key('accept_terms_continue')),
            )
            .onPressed,
        isNull,
      );
      expect(find.textContaining('zero tolerance'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        h.requests.where((r) => r.url.path.startsWith('/api/v3/auth/')),
        isEmpty,
      );
      await tester.tap(find.byKey(const Key('v3_signin_button')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const Key('accept_terms_checkbox')),
      );
      await tester.tap(find.byKey(const Key('accept_terms_checkbox')));
      await tester.pump();
      await tester.ensureVisible(
        find.byKey(const Key('accept_terms_continue')),
      );
      await tester.tap(find.byKey(const Key('accept_terms_continue')));
      await tester.pumpAndSettle();
      expect(await const TermsAcceptanceStore().hasAcceptedCurrent(), isTrue);
      expect(find.byKey(const Key('v3_auth_handle_input')), findsOneWidget);
      await tester.tap(find.byKey(const Key('v3_auth_mode_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('v3_auth_passkey_button')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      h.dispose();
    },
  );

  testWidgets(
    'block hides every loaded card before network finishes and persists for retry',
    (tester) async {
      final h = fixture.Harness();
      await h.login();
      final delivery = Completer<http.Response>();
      h.override = (r) async =>
          r.url.path == '/api/v3/safety/reports' ? delivery.future : null;
      await tester.pumpWidget(
        app(
          Scaffold(
            body: ListView(
              children: [
                V3PostCard(item: target, service: h.service),
                V3PostCard(
                  item: const AppViewTimelineItem(
                    entityType: 'post',
                    entityId: 'reply',
                    authorDid: fixture.bob,
                    payload: {'content': 'Another post by bob'},
                  ),
                  service: h.service,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('v3_safety_menu_note_bad-note')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('v3_block_user')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('report_reason_spam')));
      await tester.tap(find.byKey(const Key('report_reason_spam')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const Key('block_and_report_submit_button')),
      );
      await tester.tap(find.byKey(const Key('block_and_report_submit_button')));
      await tester.pumpAndSettle();
      // The open sheet retains the summary of the report being submitted.
      expect(
        find.descendant(
          of: find.byType(V3PostCard),
          matching: find.text('Reported post'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(V3PostCard),
          matching: find.text('Another post by bob'),
        ),
        findsNothing,
      );
      expect(h.service.safety.blocked, contains(fixture.bob));
      expect(h.service.safety.pendingCount, 1);
      final persisted = await h.sessionStore.loadSafety(fixture.alice);
      expect(persisted!['blocked'], contains(fixture.bob));
      delivery.complete(fixture.jsonResponse({'error': 'unavailable'}, 503));
      await tester.pumpAndSettle();
      expect(h.service.safety.pendingCount, 1);
      expect(find.text('Not delivered yet'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('block_and_report_submit_button')),
          matching: find.text(
            lookupAppLocalizations(const Locale('en')).v3rRetry,
          ),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('v3_report_close')));
      await tester.pumpAndSettle();
      final request = h.requests.singleWhere(
        (r) => r.url.path == '/api/v3/safety/reports',
      );
      expect(request.headers['authorization'], 'Bearer token-1');
      expect(jsonDecode(request.body)['event_type'], 'block_user');
      expect(jsonDecode(request.body).containsKey('reporter_did'), isFalse);
      h.override = (r) async => r.url.path == '/api/v3/safety/reports'
          ? fixture.jsonResponse({
              'event': {
                'id': 1,
                'event_type': jsonDecode(r.body)['event_type'],
                'target_ref':
                    "${jsonDecode(r.body)['entity_type']}:${jsonDecode(r.body)['entity_id']}",
              },
            }, 201)
          : null;
      await tester.pumpWidget(app(V3SafetyScreen(service: h.service)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('v3_safety_retry')));
      await tester.pumpAndSettle();
      expect(h.service.safety.pendingCount, 0);
      await tester.tap(find.byKey(const Key('v3_unblock_${fixture.bob}')));
      await tester.pumpAndSettle();
      expect(h.service.safety.blocked, isEmpty);
      await tester.pumpWidget(const SizedBox());
      h.dispose();
    },
  );

  testWidgets(
    'reply report goes to hosted intake and detail filters every blocked author card',
    (tester) async {
      final h = fixture.Harness();
      await h.login();
      h.override = (r) async {
        if (r.url.path == '/api/v3/safety/reports') {
          return fixture.jsonResponse({
            'event': {
              'id': 2,
              'event_type': jsonDecode(r.body)['event_type'],
              'target_ref':
                  "${jsonDecode(r.body)['entity_type']}:${jsonDecode(r.body)['entity_id']}",
            },
          }, 201);
        }
        if (r.url.path.contains('thread')) {
          return fixture.jsonResponse({
            'items': [targetJson('reply', 'post', 'Bad reply')],
          });
        }
        return null;
      };
      await tester.pumpWidget(
        app(V3ThreadDetailScreen(service: h.service, thread: target)),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const Key('v3_safety_menu_post_reply')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('v3_safety_menu_post_reply')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('v3_report_content')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('report_reason_spam')));
      await tester.tap(find.byKey(const Key('report_reason_spam')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('report_submit_button')));
      await tester.tap(find.byKey(const Key('report_submit_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('v3_report_success')), findsOneWidget);
      await tester.tap(find.byKey(const Key('v3_report_done')));
      await tester.pumpAndSettle();
      expect(h.service.safety.pendingCount, 0);
      expect(h.service.safety.blocked, isEmpty);
      await h.service.safety.report(
        authorDid: fixture.bob,
        entityType: 'post',
        entityId: 'reply',
        reasonCode: 'harassment',
        block: true,
      );
      await tester.pumpAndSettle();
      expect(find.text('Bad reply'), findsNothing);
      expect(find.text('Reported post'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      h.dispose();
    },
  );

  test('secure preferences and pending reports survive restart, isolate Core/accounts, and retry idempotently', () async {
    final memory = InMemoryV3Store();
    final store = V3SessionStore(storage: memory, coreOrigin: fixture.origin);
    final state = V3SafetyState(load: store.loadSafety, save: store.saveSafety);
    await state.activate(
      fixture.alice,
      (_) async => throw StateError('offline'),
    );
    expect(
      await state.report(
        authorDid: fixture.bob,
        entityType: 'note',
        entityId: 'n',
        reasonCode: 'spam',
        block: true,
      ),
      isFalse,
    );
    state.dispose();
    final restored = V3SafetyState(
      load: store.loadSafety,
      save: store.saveSafety,
    );
    addTearDown(restored.dispose);
    final delivered = <Map<String, dynamic>>[];
    await restored.activate(
      fixture.bob,
      (report) async => delivered.add(report),
    );
    expect(restored.blocked, isEmpty);
    expect(restored.pendingCount, 0);
    await restored.activate(
      fixture.alice,
      (report) async => delivered.add(report),
    );
    expect(restored.blocked, contains(fixture.bob));
    expect(restored.pendingCount, 1);
    await restored.flush();
    expect(delivered.single['entity_id'], 'n');
    expect(restored.pendingCount, 0);
    expect(
      await V3SessionStore(
        storage: memory,
        coreOrigin: 'https://other.test',
      ).loadSafety(fixture.alice),
      isNull,
    );
    await restored.unblock(fixture.bob);
    expect((await store.loadSafety(fixture.alice))!['blocked'], isEmpty);
  });

  testWidgets('mismatched receipt stays queued and a bounded retry recovers', (
    tester,
  ) async {
    final h = fixture.Harness();
    await h.login();
    var attempts = 0;
    h.override = (r) async => r.url.path == '/api/v3/safety/reports'
        ? fixture.jsonResponse({
            'event': {
              'id': 91,
              'event_type': 'block_user',
              'target_ref': ++attempts == 1 ? 'note:wrong' : 'note:n',
            },
          })
        : null;
    expect(
      await h.service.safety.report(
        authorDid: fixture.bob,
        entityType: 'note',
        entityId: 'n',
        reasonCode: 'spam',
        block: true,
      ),
      isFalse,
    );
    expect(h.service.safety.pendingCount, 1);
    await tester.pump(const Duration(seconds: 10));
    expect(h.service.safety.pendingCount, 0);
    expect(h.service.lastSafetyReceipt, 91);
    await tester.pump(const Duration(seconds: 30));
    expect(attempts, 2);
    h.dispose();
  });

  test('account switch during delivery never sends queued report as the new account', () async {
    final h = fixture.Harness();
    addTearDown(h.dispose);
    await h.login();
    final send = Completer<http.Response>();
    h.override = (r) async =>
        r.url.path == '/api/v3/safety/reports' ? send.future : null;
    final reporting = h.service.safety.report(
      authorDid: fixture.bob,
      entityType: 'note',
      entityId: 'n',
      reasonCode: 'spam',
      block: true,
    );
    while (h.requests
        .where((r) => r.url.path == '/api/v3/safety/reports')
        .isEmpty) {
      await Future<void>.delayed(Duration.zero);
    }
    h.did = fixture.bob;
    await h.login();
    send.complete(
      fixture.jsonResponse({
        'event': {'id': 3, 'event_type': 'block_user', 'target_ref': 'note:n'},
      }),
    );
    expect(await reporting, isFalse);
    expect(h.service.safety.owner, fixture.bob);
    expect(h.service.safety.pendingCount, 0);
    expect(h.service.safety.blocked, isEmpty);
    expect(
      h.requests
          .where((r) => r.url.path == '/api/v3/safety/reports')
          .single
          .headers['authorization'],
      'Bearer token-1',
    );
  });

  test(
    'one failed target does not prevent other reports reaching the operator',
    () async {
      final store = V3SessionStore(storage: InMemoryV3Store());
      final state = V3SafetyState(
        load: store.loadSafety,
        save: store.saveSafety,
      );
      addTearDown(state.dispose);
      final sent = <String>[];
      await state.activate(fixture.alice, (report) async {
        if (report['entity_id'] == 'removed') throw StateError('unavailable');
        sent.add(report['entity_id'] as String);
      });
      await state.report(
        authorDid: fixture.bob,
        entityType: 'note',
        entityId: 'removed',
        reasonCode: 'spam',
        block: true,
      );
      expect(
        await state.report(
          authorDid: 'did:elix:other',
          entityType: 'note',
          entityId: 'current',
          reasonCode: 'spam',
        ),
        isTrue,
      );
      expect(state.pendingCount, 1);
      expect(sent, ['current']);
      expect(state.blocked, contains(fixture.bob));
    },
  );

  testWidgets('feed refresh and late engagement cannot reveal a blocked author', (
    tester,
  ) async {
    final h = fixture.Harness();
    await h.login();
    final engagement = Completer<http.Response>();
    h.override = (r) async {
      if (r.url.path == '/api/v3/safety/reports') {
        return fixture.jsonResponse({
          'event': {
            'id': 4,
            'event_type': jsonDecode(r.body)['event_type'],
            'target_ref':
                "${jsonDecode(r.body)['entity_type']}:${jsonDecode(r.body)['entity_id']}",
          },
        });
      }
      if (r.url.path == '/api/v1/engagement') return engagement.future;
      if (['/api/v1/explore', '/api/v3/home'].contains(r.url.path)) {
        return fixture.jsonResponse({
          'items': [targetJson('bad-note', 'note', 'Blocked feed body')],
        });
      }
      return null;
    };
    await tester.pumpWidget(
      V3ThinClientApp(service: h.service, locale: const Locale('en')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Blocked feed body'), findsOneWidget);
    await h.service.safety.report(
      authorDid: fixture.bob,
      entityType: 'note',
      entityId: 'bad-note',
      reasonCode: 'spam',
      block: true,
    );
    await tester.pumpAndSettle();
    expect(find.text('Blocked feed body'), findsNothing);
    engagement.complete(
      fixture.jsonResponse({
        'items': [targetJson('bad-note', 'note', 'Blocked feed body')],
      }),
    );
    await tester.pumpAndSettle();
    expect(find.text('Blocked feed body'), findsNothing);
    final refresh = tester.widget<RefreshIndicator>(
      find.byType(RefreshIndicator).first,
    );
    await refresh.onRefresh();
    await tester.pumpAndSettle();
    expect(find.text('Blocked feed body'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    h.dispose();
  });
}
