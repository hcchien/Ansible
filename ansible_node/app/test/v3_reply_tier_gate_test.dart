import 'package:ansible_domain/ansible_domain.dart';
import 'package:ansible_node/l10n/app_localizations.dart';
import 'package:ansible_node/screens/v3_verification_widgets.dart';
import 'package:ansible_node/services/terms_acceptance_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'v3_native_lifecycle_test.dart' as fixture;

const thread = AppViewTimelineItem(
  entityType: 'thread',
  entityId: 'gated-thread',
  authorDid: fixture.bob,
  boardId: 'gated-board',
  payload: {'content': 'A gated discussion'},
);

void main() {
  setUp(
    () => SharedPreferences.setMockInitialValues({
      TermsAcceptanceStore.preferenceKey: TermsAcceptanceStore.currentVersion,
    }),
  );
  TextField field(WidgetTester tester) =>
      tester.widget<TextField>(find.byKey(const Key('v3_reply_body')));

  Future<fixture.Harness> open(
    WidgetTester tester,
    int userTier,
    int? requiredTier, {
    bool cached = false,
    bool login = true,
    Locale locale = const Locale('zh'),
  }) async {
    tester.view.physicalSize = const Size(900, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final h = fixture.Harness();
    h.tier = userTier;
    if (login) await h.login();
    h.override = (r) async {
      if (r.url.path == '/api/v1/forum-host/boards') {
        return fixture.jsonResponse({
          'boards': [
            {
              'hosted_board_id': 'other-board',
              'posting_policy': {'min_post_tier': 2},
            },
            {
              'hosted_board_id': 'gated-board',
              'posting_policy': <String, dynamic>{
                if (requiredTier != null) 'min_post_tier': requiredTier,
              },
            },
          ],
        });
      }
      return null;
    };
    if (cached) await h.service.fetchPublicBoards();
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: V3ThreadDetailScreen(service: h.service, thread: thread),
      ),
    );
    await tester.pumpAndSettle();
    return h;
  }

  Future<void> close(WidgetTester tester, fixture.Harness h) async {
    await tester.pumpWidget(const SizedBox());
    h.dispose();
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final finder = find.byKey(Key(key));
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  void dismiss(WidgetTester tester, String key) {
    Navigator.of(tester.element(find.byKey(Key(key)))).pop();
  }

  testWidgets('Lv.1 board disables replies until account verification', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final h = await open(tester, 0, 1, cached: true);
    const hint = '此看板需 Lv.1 帳號驗證才能回覆';
    expect(field(tester).enabled, isFalse);
    expect(field(tester).readOnly, isTrue);
    expect(find.text(hint), findsOneWidget);
    expect(
      tester.getSemantics(find.byKey(const Key('v3_reply_blocked'))).label,
      hint,
    );
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('v3_publish_reply')))
          .onPressed,
      isNull,
    );
    expect(find.text('用 Google 或 GitHub 驗證'), findsOneWidget);

    await tap(tester, 'v3_reply_verify');
    expect(find.byKey(const Key('v3_lv1_oauth_only')), findsOneWidget);
    expect(find.byKey(const Key('v3_passport_doc_number_input')), findsNothing);
    dismiss(tester, 'v3_lv1_oauth_only');
    await tester.pumpAndSettle();
    expect(field(tester).enabled, isFalse);

    await tap(tester, 'v3_reply_verify');
    h.tier = 1;
    await h.service.refreshAccount();
    await tester.pumpAndSettle();
    await tap(tester, 'v3_verify_return');
    expect(find.byType(V3ThreadDetailScreen), findsOneWidget);
    expect(field(tester).enabled, isTrue);
    expect(find.text(hint), findsNothing);
    expect(find.byKey(const Key('v3_reply_verify')), findsNothing);
    await tester.enterText(find.byKey(const Key('v3_reply_body')), 'Reply');
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('v3_publish_reply')))
          .onPressed,
      isNotNull,
    );
    semantics.dispose();
    await close(tester, h);
  });

  for (final userTier in [0, 1]) {
    testWidgets(
      'Lv.2 board opens passport verification for user level ' +
          userTier.toString(),
      (tester) async {
        final semantics = tester.ensureSemantics();
        final h = await open(tester, userTier, 2);
        const hint = '此看板需 Lv.2 證件驗證才能回覆';
        expect(field(tester).enabled, isFalse);
        expect(field(tester).decoration!.hintText, hint);
        expect(
          tester.getSemantics(find.byKey(const Key('v3_reply_blocked'))).label,
          hint,
        );
        await tap(tester, 'v3_reply_blocked');
        expect(
          find.byKey(const Key('v3_passport_doc_number_input')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('v3_lv1_oauth_only')), findsNothing);
        expect(
          tester
              .widget<SegmentedButton<int>>(find.byType(SegmentedButton<int>))
              .selected,
          {2},
        );
        dismiss(tester, 'v3_passport_doc_number_input');
        await tester.pumpAndSettle();
        await tap(tester, 'v3_reply_verify');
        expect(
          find.byKey(const Key('v3_passport_doc_number_input')),
          findsOneWidget,
        );
        h.tier = 2;
        await h.service.refreshAccount();
        await tester.pumpAndSettle();
        dismiss(tester, 'v3_passport_doc_number_input');
        await tester.pumpAndSettle();
        expect(field(tester).enabled, isTrue);
        expect(find.byKey(const Key('v3_reply_blocked')), findsNothing);
        semantics.dispose();
        await close(tester, h);
      },
    );
  }

  for (final c in <List<int?>>[
    [0, null],
    [0, 0],
    [1, 1],
    [2, 1],
    [2, 2],
  ]) {
    testWidgets('enabled reply: user and board ' + c.join('/'), (tester) async {
      final h = await open(tester, c[0]!, c[1]);
      expect(field(tester).enabled, isTrue);
      expect(find.byKey(const Key('v3_reply_blocked')), findsNothing);
      await close(tester, h);
    });
  }

  testWidgets('English reply hint and matching semantics', (tester) async {
    final semantics = tester.ensureSemantics();
    final h = await open(tester, 0, 1, locale: const Locale('en'));
    const hint = 'Replying on this board requires Lv.1 Account check';
    expect(field(tester).enabled, isFalse);
    expect(find.text(hint), findsOneWidget);
    expect(
      tester.getSemantics(find.byKey(const Key('v3_reply_blocked'))).label,
      hint,
    );
    expect(find.text('Verify with Google or GitHub'), findsOneWidget);
    semantics.dispose();
    await close(tester, h);
  });

  testWidgets('signed-out users do not see the gated reply box', (
    tester,
  ) async {
    final h = await open(tester, 0, 1, login: false);
    expect(find.byKey(const Key('v3_reply_body')), findsNothing);
    await close(tester, h);
  });
}
