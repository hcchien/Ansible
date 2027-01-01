import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ansible_node/services/terms_acceptance_store.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:ansible_domain/ansible_domain.dart';
import 'package:ansible_node/l10n/app_localizations.dart';
import 'package:ansible_node/screens/v3_verification_widgets.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ansible_node/screens/v3_thin_client_shell.dart';
import 'package:ansible_node/screens/v3_editorial_widgets.dart';
import 'package:ansible_node/services/v3_session_store.dart';
import 'package:ansible_node/screens/v3_public_composer.dart';
import 'package:ansible_node/theme/ansible_design.dart';

import 'v3_native_lifecycle_test.dart' as fixture;

Map<String, dynamic> post(
  String id,
  String text, {
  String type = 'murmur',
  String? author,
}) => {
  'entity_type': type,
  'entity_id': id,
  'author_did': author ?? fixture.alice,
  'author_handle': 'hcchien',
  'reputation_tier': 'sms_verified',
  'created_at': '2026-12-11T02:00:00Z',
  'payload': {'content': text, if (type == 'note') 'title': '讓想法有繼續生長的空間'},
};
const boards = [
  {
    'hosted_board_id': 'general',
    'title': '城市與日常',
    'description': '一起思考我們想生活的地方。',
    'posting_policy': {'min_post_tier': 'sms_verified'},
  },
];

Future<void> capture(WidgetTester tester, String name) async {
  if (Platform.environment['ELIX_CAPTURE_REDESIGN'] != '1') return;
  await tester.pumpAndSettle();
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const Key('capture')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('../../deliverables/app-redesign/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  setUp(
    () => SharedPreferences.setMockInitialValues({
      TermsAcceptanceStore.preferenceKey: TermsAcceptanceStore.currentVersion,
    }),
  );
  late fixture.Harness h;
  var disposed = false;
  setUp(() {
    disposed = false;
    h = fixture.Harness();
    TestWidgetsFlutterBinding.instance.platformDispatcher.localeTestValue =
        const Locale('zh');
  });
  tearDown(() {
    if (!disposed) h.dispose();
    TestWidgetsFlutterBinding.instance.platformDispatcher
        .clearLocaleTestValue();
  });
  testWidgets(
    'public profile keeps long identifiers in a disclosure at large text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final did = 'did:elix:z${'a' * 52}';
      await tester.pumpWidget(
        MaterialApp(
          theme: v3EditorialTheme(Brightness.dark),
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: V3PublicProfile(
              service: h.service,
              did: did,
              handle: 'mira.elix.cool',
              posts: const [],
              onOpen: (_) {},
            ),
          ),
        ),
      );
      expect(find.text('@mira.elix.cool'), findsOneWidget);
      expect(find.text(did), findsNothing);
      expect(find.text('目前沒有公開貼文。'), findsOneWidget);
      await tester.tap(find.byType(ExpansionTile));
      await tester.pumpAndSettle();
      expect(find.text(did), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  setUpAll(() async {
    final loader = FontLoader('Noto Sans TC')
      ..addFont(rootBundle.load('assets/fonts/NotoSansTC-400.ttf'));
    await loader.load();
    await (FontLoader(
      'Noto Serif TC',
    )..addFont(rootBundle.load('assets/fonts/NotoSerifTC-400.ttf'))).load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    // Widget previews have no OS font fallback. Match the phone's CJK glyphs.
    final fallback = File('/System/Library/Fonts/STHeiti Light.ttc');
    if (Platform.environment['ELIX_CAPTURE_REDESIGN'] == '1' &&
        await fallback.exists()) {
      final bytes = await fallback.readAsBytes();
      await (FontLoader(
        'PingFang TC',
      )..addFont(Future.value(bytes.buffer.asByteData()))).load();
    }
  });

  Future<void> shell(
    WidgetTester tester, {
    bool dark = false,
    Size size = const Size(390, 844),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.platformBrightnessTestValue = dark
        ? Brightness.dark
        : Brightness.light;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearPlatformBrightnessTestValue();
    });
    await tester.pumpWidget(
      RepaintBoundary(
        key: const Key('capture'),
        child: V3ThinClientApp(service: h.service, locale: const Locale('zh')),
      ),
    );
    await tester.pumpAndSettle();
  }

  void feedFixture() {
    h.override = (r) async {
      if (r.url.path == '/api/v1/forum-host/boards') {
        return fixture.jsonResponse({'boards': boards});
      }
      if (r.url.path == '/api/v1/search') {
        return fixture.jsonResponse({
          'posts': [post('search', '搜尋找到的構想')],
        });
      }
      if (r.url.path == '/api/v1/timeline') {
        return fixture.jsonResponse({
          'items': [post('mine', '我的公開構想')],
        });
      }
      if (r.url.path == '/api/v1/board-feed') {
        return fixture.jsonResponse({
          'items': [post('board', '看板裡的討論', type: 'thread')],
        });
      }
      if (['/api/v1/explore', '/api/v3/home'].contains(r.url.path)) {
        return fixture.jsonResponse({
          'items': [
            {
              ...post('idea', '如果公共討論的起點，是一個還沒想完的問題，而不是急著表態呢？'),
              'reputation_tier': 'verified_human',
              'author_handle': 'elix_demo',
            },
            post(
              'note',
              '一個好的討論空間，應該容得下猶豫、補充與改變想法。今天想從一段日常觀察開始。',
              type: 'note',
            ),
          ],
        });
      }
      return null;
    };
  }

  for (final size in [const Size(320, 780), const Size(1024, 900)]) {
    testWidgets('all destinations and settings adapt to $size', (tester) async {
      feedFixture();
      await tester.runAsync(h.login);
      tester.platformDispatcher.textScaleFactorTestValue = size.width < 400
          ? 2
          : 1;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await shell(tester, size: size, dark: size.width > 800);
      // Session restoration uses futures created during runAsync(login).
      // Drain that I/O before advancing the widget clock through animations.
      await tester.runAsync(h.service.restoreSession);
      await tester.pumpAndSettle();
      expect(
        find.byType(NavigationRail),
        size.width > 800 ? findsOneWidget : findsNothing,
      );
      expect(
        find.byType(NavigationBar),
        size.width > 800 ? findsNothing : findsOneWidget,
      );
      for (final tab in [0, 1, 2, 3]) {
        await tester.tap(find.byKey(Key('v3_nav_$tab')));
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'destination $tab at $size',
        );
        await capture(tester, '${size.width.toInt()}-destination-$tab');
      }
      await tester.tap(find.byKey(const Key('v3_account_settings')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('v3_account_custody_class_label')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await capture(tester, '${size.width.toInt()}-settings');
      await tester.pumpWidget(const SizedBox());
      h.dispose();
      disposed = true;
    });
  }

  testWidgets('compact verification badges disclose distinct tiers on tap', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: const [
              V3VerificationBadge(tier: V3TrustTier.lv1SmsHuman, compact: true),
              V3VerificationBadge(
                tier: V3TrustTier.lv2StrongHuman,
                compact: true,
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.byIcon(Icons.verified_outlined), findsOneWidget);
    expect(find.byIcon(Icons.verified), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Lv.1 帳號驗證')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Lv.2 證件驗證')), findsOneWidget);
    await tester.tap(find.byKey(const Key('v3_badge_lv1')));
    await tester.pumpAndSettle();
    expect(find.textContaining('不保證每個帳號背後都是不同的真人'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('v3_badge_lv2')));
    await tester.pumpAndSettle();
    expect(find.text('此帳號已完成證件驗證，目前主要使用護照 NFC。'), findsOneWidget);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  for (final dark in [false, true]) {
    testWidgets('editorial shell and board context at phone size, dark=$dark', (
      tester,
    ) async {
      feedFixture();
      await shell(tester, dark: dark);
      expect(
        find.text('動態'),
        findsWidgets,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((w) => w.data)
            .join('|'),
      );
      expect(
        find.textContaining('如果公共討論'),
        findsOneWidget,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((w) => w.data)
            .join('|'),
      );
      expect(find.text('驗證優先'), findsOneWidget);
      expect(find.text('只看 Lv.2'), findsOneWidget);
      expect(find.textContaining('真人'), findsNothing);
      expect(find.byKey(const Key('v3_nav_2')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture(tester, dark ? 'feed-dark' : 'feed-light');
      await tester.tap(find.byKey(const Key('v3_nav_1')));
      await tester.pumpAndSettle();
      await capture(tester, dark ? 'boards-dark' : 'boards-light');
      await tester.tap(find.byKey(const Key('v3_board_general')));
      await tester.pumpAndSettle();
      expect(
        h.requests
            .lastWhere((r) => r.url.path == '/api/v1/board-feed')
            .url
            .queryParameters['board_id'],
        'general',
      );
      expect(find.text('看板裡的討論'), findsOneWidget);
      await capture(tester, dark ? 'board-detail-dark' : 'board-detail-light');
      await tester.tap(find.byKey(const Key('v3_compose_fab')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('v3_compose_title')), findsOneWidget);
      expect(find.text('城市與日常'), findsOneWidget);
      expect(find.byKey(const Key('v3_auth_handle_input')), findsNothing);
      expect(tester.takeException(), isNull);
      await capture(tester, dark ? 'composer-dark' : 'composer-light');
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final dark in [false, true]) {
    testWidgets('inline reply is visible at phone size, dark=$dark', (
      tester,
    ) async {
      await tester.runAsync(h.login);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(
        RepaintBoundary(
          key: const Key('capture'),
          child: MaterialApp(
            theme: dark ? AnsibleDesign.darkTheme() : AnsibleDesign.theme(),
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: V3ThreadDetailScreen(
              service: h.service,
              thread: const AppViewTimelineItem(
                entityType: 'murmur',
                entityId: 'idea',
                authorDid: fixture.alice,
                authorHandle: 'hcchien',
                authorReputationTier: 'verified_human',
                payload: {'content': '如果公共討論的起點，是一個還沒想完的問題，而不是急著表態呢？'},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final field = find.byKey(const Key('v3_reply_body'));
      expect(field, findsOneWidget);
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isFalse);
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
      await capture(tester, dark ? 'inline-reply-dark' : 'inline-reply-light');
      await tester.tap(find.byKey(const Key('v3_reply_idea')));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final dark in [false, true]) {
    testWidgets(
      'mixed feed identifies boards with shared card typography, dark=$dark',
      (tester) async {
        h.override = (request) async {
          if (request.url.path == '/api/v1/forum-host/boards') {
            return fixture.jsonResponse({
              'boards': [
                {...boards.first, 'board_id': 298},
              ],
            });
          }
          if (request.url.path == '/api/v1/explore' ||
              request.url.path == '/api/v1/board-feed') {
            return fixture.jsonResponse({
              'items': [
                {
                  ...post('topic', '一起聊聊生活中的觀察。', type: 'thread'),
                  'board_id': '298',
                  'payload': {'title': '看板中的一個想法', 'content': '一起聊聊生活中的觀察。'},
                },
                if (request.url.path == '/api/v1/explore')
                  post('personal', '這是個人的公開構想。'),
              ],
            });
          }
          return null;
        };
        await shell(tester, dark: dark);
        expect(find.text('看板 · 城市與日常'), findsOneWidget);
        expect(find.byKey(const Key('v3_post_board_personal')), findsNothing);
        final title = tester.widget<Text>(find.text('看板中的一個想法'));
        final body = tester.widget<Text>(find.text('一起聊聊生活中的觀察。'));
        expect(title.style!.fontSize, body.style!.fontSize);
        expect(tester.takeException(), isNull);
        await capture(
          tester,
          dark ? 'board-context-dark' : 'board-context-light',
        );
        await tester.tap(find.byKey(const Key('v3_nav_1')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('v3_board_general')));
        await tester.pumpAndSettle();
        expect(find.text('看板中的一個想法'), findsOneWidget);
        expect(find.byKey(const Key('v3_post_board_topic')), findsNothing);
        expect(tester.widget<Text>(find.text('看板中的一個想法')).style, title.style);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('Me keeps scroll position separate from DID disclosure', (
    tester,
  ) async {
    h.tier = 1;
    h.override = (request) async => request.url.path == '/api/v1/timeline'
        ? fixture.jsonResponse({
            'items': List.generate(12, (i) => post('mine-$i', '我的公開構想 $i')),
          })
        : null;
    await tester.runAsync(h.login);
    await shell(tester, dark: true, size: const Size(440, 956));

    Future<void> selectTab(int index) async {
      await tester.tap(find.byKey(Key('v3_nav_$index')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    await selectTab(3);
    final disclosure = find.text('帳號識別碼（DID）');
    expect(disclosure, findsOneWidget);
    final beforeScroll = tester.getTopLeft(disclosure).dy;
    await tester.drag(find.text('公開貼文'), const Offset(0, -100));
    await tester.pumpAndSettle();
    final afterScroll = tester.getTopLeft(disclosure).dy;
    expect(afterScroll, lessThan(beforeScroll));
    await selectTab(0);
    await selectTab(3);
    expect(disclosure, findsOneWidget);
    expect(tester.getTopLeft(disclosure).dy, closeTo(afterScroll, 1));
    await tester.tap(disclosure);
    await tester.pumpAndSettle();
    await selectTab(0);
    await selectTab(3);
    final identifier = find.descendant(
      of: find.byType(V3ProfileHeader),
      matching: find.byType(SelectableText),
    );
    expect(identifier, findsOneWidget);
    await tester.tap(disclosure);
    await tester.pumpAndSettle();
    await selectTab(2);
    await selectTab(3);
    expect(identifier, findsNothing);
    expect(find.text('我的公開構想 0'), findsOneWidget);
    expect(find.byType(ErrorWidget), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'explore searches server and Me loads only current author timeline',
    (tester) async {
      feedFixture();
      await tester.runAsync(h.login);
      await shell(tester);
      await tester.tap(find.byKey(const Key('v3_nav_2')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('v3_explore_search')),
        '公共空間',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(
        find.text('搜尋找到的構想'),
        findsOneWidget,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((w) => w.data)
            .join('|'),
      );
      await tester.tap(find.byKey(const Key('v3_nav_3')));
      await tester.pumpAndSettle();
      expect(
        jsonDecode(
          h.requests.lastWhere((r) => r.url.path == '/api/v1/timeline').body,
        )['dids'],
        [fixture.alice],
      );
      expect(find.text('我的公開構想'), findsOneWidget);
      expect(find.byKey(const Key('v3_logout_button')), findsNothing);
      await capture(tester, 'my-content');
      await tester.runAsync(h.service.logout);
      await tester.pumpAndSettle();
      expect(find.text('我的公開構想'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('late explore result cannot overwrite a different destination', (
    tester,
  ) async {
    final pending = Completer<void>();
    h.override = (r) async {
      if (r.url.path == '/api/v1/explore') {
        await pending.future;
        return fixture.jsonResponse({
          'items': [post('late', 'stale post')],
        });
      }
      return null;
    };
    await tester.pumpWidget(
      V3ThinClientApp(service: h.service, locale: const Locale('zh')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('v3_nav_1')));
    await tester.pumpAndSettle();
    pending.complete();
    await tester.pumpAndSettle();
    expect(find.text('stale post'), findsNothing);
    expect(find.text('還沒有公開看板'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'guest draft survives login and verification, requires separate confirmation',
    (tester) async {
      h.tier = 0;
      FlutterSecureStorage.setMockInitialValues({});
      final signedIn = Completer<void>();
      final verified = Completer<void>();
      await tester.pumpWidget(
        MaterialApp(
          theme: AnsibleDesign.theme(),
          home: Scaffold(
            body: V3PublicComposer(
              service: h.service,
              boards: boards,
              initialType: 'thread',
              initialBoardId: 'general',
              onRequireSignIn: () => signedIn.future,
              onVerify: (_) => verified.future,
            ),
          ),
        ),
      );
      await tester.enterText(find.byKey(const Key('v3_compose_title')), '保留標題');
      await tester.enterText(
        find.byKey(const Key('v3_compose_content')),
        '保留草稿正文',
      );
      Future<void> next() async {
        await tester.ensureVisible(find.byKey(const Key('v3_compose_submit')));
        await tester.tap(find.byKey(const Key('v3_compose_submit')));
        await tester.pumpAndSettle();
      }

      await next(); // login prompt only
      await tester.runAsync(h.login);
      signedIn.complete();
      await tester.pumpAndSettle();
      expect(h.service.isAuthenticated, isTrue);
      expect(find.text('保留草稿正文'), findsOneWidget);
      await next(); // verification prompt only
      h.tier = 1;
      await tester.runAsync(h.service.refreshAccount);
      verified.complete();
      await tester.pumpAndSettle();
      expect(h.service.trustTier.level, 1);
      expect(h.requests.where((r) => r.url.path == '/api/v3/content'), isEmpty);
      await next(); // review only
      expect(find.text('保留草稿正文'), findsOneWidget);
      expect(h.requests.where((r) => r.url.path == '/api/v3/content'), isEmpty);
      await next(); // explicit publish
      final write = h.requests.singleWhere(
        (r) => r.url.path == '/api/v3/content',
      );
      expect(jsonDecode(write.body)['payload']['content'], '保留草稿正文');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('closing a populated draft asks before discarding', (
    tester,
  ) async {
    feedFixture();
    await shell(tester);
    await tester.tap(find.byKey(const Key('v3_compose_fab')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('v3_compose_content')),
      '留下這段文字',
    );
    await tester.tap(find.byKey(const Key('v3_compose_close')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('繼續撰寫'));
    await tester.pumpAndSettle();
    expect(find.text('留下這段文字'), findsOneWidget);
    await tester.tap(find.byKey(const Key('v3_compose_close')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('v3_discard_draft')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('v3_compose_content')), findsNothing);
    expect(h.requests.where((r) => r.url.path == '/api/v3/content'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'pagination deduplicates repeated content and stops repeated cursors',
    (tester) async {
      h.override = (r) async {
        if (r.url.path == '/api/v1/explore') {
          final second = r.url.queryParameters['cursor'] == '10';
          expect(r.url.queryParameters['limit'], second ? '50' : '10');
          return fixture.jsonResponse({
            'items': [
              post('first', 'First post'),
              if (second) post('second', 'Second post'),
            ],
            'has_more': true,
            'next_cursor': 10,
          });
        }
        return null;
      };
      await shell(tester);
      await tester.ensureVisible(find.byKey(const Key('v3_load_more')));
      await tester.tap(find.byKey(const Key('v3_load_more')));
      await tester.pumpAndSettle();
      expect(find.text('First post'), findsOneWidget);
      expect(find.text('Second post'), findsOneWidget);
      expect(find.byKey(const Key('v3_load_more')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'account switch cannot publish an existing draft as another person',
    (tester) async {
      await tester.runAsync(h.login);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: V3PublicComposer(service: h.service, boards: boards),
          ),
        ),
      );
      await tester.enterText(
        find.byKey(const Key('v3_compose_content')),
        'Original account draft',
      );
      await tester.runAsync(() async {
        await h.service.logout();
        h.did = fixture.bob;
        await h.login();
      });
      await tester.ensureVisible(find.byKey(const Key('v3_compose_submit')));
      await tester.tap(find.byKey(const Key('v3_compose_submit')));
      await tester.pumpAndSettle();
      expect(find.textContaining('登入帳號已變更'), findsOneWidget);
      expect(h.requests.where((r) => r.url.path == '/api/v3/content'), isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'large text and keyboard leave guest composer and sign-in reachable',
    (tester) async {
      feedFixture();
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await shell(tester);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const Key('v3_compose_fab')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('v3_compose_content')),
        'A thought before signing in',
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('v3_compose_submit')));
      await tester.tap(find.byKey(const Key('v3_compose_submit')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('accept_terms_checkbox')),
        150,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('accept_terms_checkbox')));
      await tester.pump();
      await tester.scrollUntilVisible(
        find.byKey(const Key('accept_terms_continue')),
        150,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('accept_terms_continue')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const Key('v3_auth_passkey_button')),
      );
      expect(find.byKey(const Key('v3_auth_passkey_button')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
