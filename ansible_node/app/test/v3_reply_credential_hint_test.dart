import 'package:ansible_domain/ansible_domain.dart';
import 'package:ansible_node/l10n/app_localizations.dart';

import 'package:ansible_node/screens/v3_reply_composer.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'v3_native_lifecycle_test.dart' as fixture;

const item = AppViewTimelineItem(
  entityType: 'thread',
  entityId: 'thread',
  authorDid: fixture.bob,
  boardId: 'board',
  payload: {'content': 'Discussion'},
);

Map<String, dynamic> attributeBoard({int? tier = 1}) => {
  'posting_policy': <String, dynamic>{
    if (tier != null) 'min_post_tier': tier,
    'required_attributes': ['age_18_plus'],
  },
};

Map<String, dynamic> unknownBoard({int? tier = 1}) => {
  'posting_policy': <String, dynamic>{if (tier != null) 'min_post_tier': tier},
  'access_policy': {
    'read': {'requirement': 'public'},
    'post': {'requirement': 'nationality'},
    'requirements': {
      'nationality': {'credential_type': 'TaiwanCitizenshipCredential'},
    },
  },
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<fixture.Harness> open(
    WidgetTester tester,
    int tier,
    Map<String, dynamic> board,
    List<int> opened, {
    Locale locale = const Locale('zh'),
    bool? absentAttributes,
  }) async {
    final h = fixture.Harness();
    h.tier = tier;
    if (absentAttributes == true) {
      h.override = (r) async {
        if (r.url.path == '/api/v3/auth/me') {
          final account = fixture.account(fixture.alice, h.tier)
            ..remove('verified_attributes');
          return fixture.jsonResponse({'account': account});
        }
        return null;
      };
    }
    await h.login();
    if (absentAttributes == true) await h.service.refreshAccount();
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: V3ReplyComposer(
            service: h.service,
            target: item,
            board: board,
            inline: true,
            onVerify: (value) async => opened.add(value),
          ),
        ),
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

  TextField field(WidgetTester tester) =>
      tester.widget<TextField>(find.byKey(const Key('v3_reply_body')));

  const combined = '此看板需 Lv.1 帳號驗證並持有 年滿 18 歲 才能回覆';

  testWidgets('known missing credential handles missing tier first', (
    tester,
  ) async {
    final opened = <int>[];
    final h = await open(tester, 0, attributeBoard(), opened);
    expect(field(tester).enabled, isFalse);
    expect(field(tester).decoration!.hintText, combined);
    expect(find.text('用 Google 或 GitHub 驗證'), findsOneWidget);
    await tester.tap(find.byKey(const Key('v3_reply_verify')));
    await tester.pumpAndSettle();
    expect(opened, [1]);

    h.tier = 1;
    await h.service.refreshAccount();
    await tester.pumpAndSettle();
    expect(field(tester).enabled, isFalse);
    expect(field(tester).decoration!.hintText, combined);
    expect(find.text('開始證件驗證'), findsOneWidget);
    await tester.tap(find.byKey(const Key('v3_reply_verify')));
    await tester.pumpAndSettle();
    expect(opened, [1, 2]);

    h.tier = 2;
    await h.service.refreshAccount();
    await tester.pumpAndSettle();
    expect(field(tester).enabled, isTrue);
    expect(find.textContaining('此看板需'), findsNothing);
    await close(tester, h);
  });

  for (final english in [false, true]) {
    testWidgets(
      english
          ? 'unknown credential hint in English'
          : 'unknown credential hint in Chinese',
      (tester) async {
        final opened = <int>[];
        final h = await open(
          tester,
          0,
          unknownBoard(),
          opened,
          locale: Locale(english ? 'en' : 'zh'),
        );
        final hint = english
            ? 'Replying on this board requires Lv.1 Account check and Taiwanese nationality'
            : '此看板需 Lv.1 帳號驗證並持有 台灣國籍 才能回覆';
        expect(field(tester).enabled, isFalse);
        expect(find.text(hint), findsNothing);
        expect(
          field(tester).decoration!.hintText,
          english
              ? 'Replying on this board requires Lv.1 Account check'
              : '此看板需 Lv.1 帳號驗證才能回覆',
        );
        await tester.tap(find.byKey(const Key('v3_reply_verify')));
        await tester.pumpAndSettle();
        expect(opened, [1]);

        h.tier = 1;
        await h.service.refreshAccount();
        await tester.pumpAndSettle();
        expect(field(tester).enabled, isTrue);
        expect(find.text(hint), findsOneWidget);
        await tester.enterText(find.byKey(const Key('v3_reply_body')), 'Reply');
        await tester.pump();
        expect(
          tester
              .widget<FilledButton>(find.byKey(const Key('v3_publish_reply')))
              .onPressed,
          isNotNull,
        );
        await tester.tap(find.byKey(const Key('v3_reply_credential_action')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('v3_reply_credential_info')),
          findsOneWidget,
        );
        expect(opened, [1]);
        await close(tester, h);
      },
    );
  }

  testWidgets('unreported account attributes are treated as unknown', (
    tester,
  ) async {
    final h = await open(
      tester,
      1,
      attributeBoard(),
      [],
      absentAttributes: true,
    );
    expect(h.service.account!.verifiedAttributesKnown, isFalse);
    expect(field(tester).enabled, isTrue);
    expect(find.text(combined), findsOneWidget);
    await close(tester, h);
  });

  for (final board in [attributeBoard(tier: null), unknownBoard(tier: null)]) {
    testWidgets(
      board.containsKey('access_policy')
          ? 'access credential-only board remains enabled'
          : 'attribute credential-only board remains enabled',
      (tester) async {
        final h = await open(tester, 0, board, []);
        expect(field(tester).enabled, isTrue);
        expect(find.byKey(const Key('v3_reply_blocked')), findsNothing);
        await close(tester, h);
      },
    );
  }

  testWidgets('Lv.2 reply starts ID check', (tester) async {
    final opened = <int>[];
    final h = await open(
      tester,
      1,
      {
        'posting_policy': {'min_post_tier': 2},
      },
      opened,
      locale: const Locale('en'),
    );
    expect(find.text('Start ID check'), findsOneWidget);
    await tester.tap(find.byKey(const Key('v3_reply_verify')));
    await tester.pumpAndSettle();
    expect(opened, [2]);
    await close(tester, h);
  });
}
