import 'dart:convert';

import 'package:ansible_node/screens/consensus_screen.dart';
import 'package:ansible_node/services/consensus_crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'v3_native_lifecycle_test.dart' as fixture;

void main() {
  late fixture.Harness h;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    h = fixture.Harness();
  });
  tearDown(() => h.dispose());
  Widget screen() => MaterialApp(
    home: ConsensusScreen(service: h.service, board: 'general', topic: 'topic'),
  );
  final t = {
    'title': '遠端協作',
    'prompt': '遠端？',
    'host': 'host',
    'status': 'collecting',
    'min_post_tier': 0,
    'context': '背景',
    'source_urls': [],
    'statements': [
      {'id': 'anchor', 'created': 1, 'text': '立場', 'kind': 'anchor'},
      {'id': 's', 'created': 1, 'text': '公布時段', 'kind': 'ordinary'},
    ],
    'report': {'status': 'insufficient', 'items': [], 'reason_codes': []},
    'replies': [],
    'audit': [],
  };
  final viewer = {
    'moderator': false,
    'queue': ['s'],
    'anchor_slot': 0,
    'answered': [],
    'versions': {},
    'reconfirm': [],
    'own': [],
    'cases': [],
  };
  testWidgets(
    'reviewed focus stays with the article on wide and narrow screens',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1366, 900);
      addTearDown(tester.view.reset);
      h.override = (r) async => fixture.jsonResponse({
        ...t,
        'source_urls': ['https://news.example/story'],
        'source_references': [
          {
            'url': 'https://news.example/story',
            'title': '夜間公車試辦',
            'viewpoint': '輪班通勤需求',
          },
        ],
      });
      await tester.pumpWidget(
        MaterialApp(
          home: ConsensusScreen(
            service: h.service,
            board: 'elix:public',
            topic: 'topic',
          ),
        ),
      );
      for (final size in [const Size(1366, 900), const Size(375, 812)]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(find.text('news.example'), findsOneWidget);
        expect(find.text('夜間公車試辦'), findsOneWidget);
        expect(find.text('報導焦點：輪班通勤需求'), findsOneWidget);
        expect(find.text('尚未提供報導焦點'), findsNothing);
      }
    },
  );

  testWidgets(
    'public navigation adapts without losing the topic or its sources',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1366, 900);
      addTearDown(tester.view.reset);
      h.override = (r) async => fixture.jsonResponse({
        ...t,
        'source_urls': ['https://news.example/story'],
      });
      int? destination;
      await tester.pumpWidget(
        MaterialApp(
          home: ConsensusScreen(
            service: h.service,
            board: 'elix:public',
            topic: 'topic',
            navigation: (
              selected: 0,
              select: (index) => destination = index,
              compose: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(
        tester.getCenter(find.text('news.example')).dx,
        greaterThan(tester.getCenter(find.text('遠端協作')).dx),
      );
      expect(find.textContaining('個帳號'), findsNothing);
      tester.view.physicalSize = const Size(375, 812);
      await tester.pumpAndSettle();
      expect(find.byType(NavigationRail), findsNothing);
      await tester.scrollUntilVisible(
        find.text('參考報導（1 篇）'),
        160,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.text('參考報導（1 篇）'), findsOneWidget);
      expect(find.text('news.example'), findsOneWidget);
      expect(find.text('尚未提供報導焦點'), findsOneWidget);
      await tester.tap(find.byKey(const Key('v3_nav_1')));
      await tester.pumpAndSettle();
      expect(destination, 1);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('public topic uses standalone API without board credentials', (
    tester,
  ) async {
    h.override = (r) async => fixture.jsonResponse(t);
    await tester.pumpWidget(
      MaterialApp(
        home: ConsensusScreen(
          service: h.service,
          board: 'elix:public',
          topic: 'topic',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(h.requests.last.url.path, '/api/v3/public-deliberations/topic');
    expect(h.requests.last.headers['authorization'], isNull);
    expect(find.text('大家怎麼看'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('large text, dark and narrow discussion remains scrollable', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    h.override = (r) async =>
        fixture.jsonResponse({...t, 'closes_at': '2026-12-31T08:00:00Z'});
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: ConsensusScreen(
          service: h.service,
          board: 'general',
          topic: 'topic',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.textContaining('16:00（台北時間）'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('16:00（台北時間）'), findsOneWidget);
    await tester.drag(find.byType(ListView).first, const Offset(0, -480));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'source discussion can relate an existing topic without changing its owning board',
    (tester) async {
      await tester.runAsync(h.login);
      var linked = false;
      final body = <Map<String, dynamic>>[];
      h.override = (r) async {
        if (r.url.path.endsWith('/related-threads')) {
          expect(
            r.url.path,
            '/api/v3/boards/target/deliberations/topic/related-threads',
          );
          body.add(jsonDecode(r.body) as Map<String, dynamic>);
          linked = r.method == 'POST';
          return fixture.jsonResponse({'related_threads': []});
        }
        return fixture.jsonResponse({
          'boards': [
            {
              'id': 'source',
              'title': 'Source',
              'min_post_tier': 0,
              'topics': [],
            },
            {
              'id': 'target',
              'title': 'Target',
              'min_post_tier': 2,
              'topics': [
                {
                  ...t,
                  'id': 'topic',
                  'board': 'target',
                  'min_post_tier': 2,
                  'related_threads': linked
                      ? [
                          {'board_id': 'source', 'thread_id': 'thread'},
                        ]
                      : [],
                },
              ],
            },
          ],
        });
      };
      await tester.pumpWidget(
        MaterialApp(
          home: ConsensusScreen(
            service: h.service,
            board: 'source',
            source: 'thread',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('由此討論發起話題'), findsOneWidget);
      final add = find.text('關聯此話題');
      await tester.ensureVisible(add);
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(body.single, {'board_id': 'source', 'thread_id': 'thread'});
      expect(find.text('已關聯的話題'), findsOneWidget);
      final remove = find.text('取消關聯');
      await tester.ensureVisible(remove);
      await tester.tap(remove);
      await tester.pumpAndSettle();
      expect(body.length, 2);
      expect(find.text('關聯此話題'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('resume only outstanding cards and open results on completion', (
    tester,
  ) async {
    await tester.runAsync(h.login);
    var done = false;
    h.override = (r) async => fixture.jsonResponse(
      r.url.path.endsWith('/viewer')
          ? {
              ...viewer,
              'answered': ['anchor', if (done) 's'],
              'queue': [if (!done) 's'],
            }
          : t,
    );
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();
    expect(find.text('公布時段'), findsOneWidget);
    expect(find.text('立場'), findsNothing);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '同意'))
          .onPressed,
      isNull,
    );
    done = true;
    await tester.tap(find.byTooltip('重新整理'));
    await tester.pumpAndSettle();
    expect(find.text('目前的回應'), findsOneWidget);
    expect(find.text('我了解並同意上述作答方式'), findsNothing);
    expect(h.requests.where((r) => r.url.path.endsWith('/vote')), isEmpty);
  });
  testWidgets('guest sees strong shortage and explicit sample switch', (
    tester,
  ) async {
    h.override = (r) async => fixture.jsonResponse(t);
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();
    expect(find.textContaining('高信任性意見樣本不足'), findsNothing);
    expect(find.textContaining('已驗證參與者樣本不足'), findsNothing);
    expect(find.text('所有觀點'), findsNothing);
    expect(find.text('公布時段'), findsOneWidget);
    expect(find.text('說說你的看法'), findsNothing);
    await tester.ensureVisible(find.text('先看看目前結果'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('先看看目前結果'));
    await tester.pumpAndSettle();
    expect(find.textContaining('已驗證參與者樣本不足'), findsOneWidget);
    expect(find.textContaining('高信任性意見樣本不足'), findsNothing);
    await tester.tap(find.text('全體意見'));
    await tester.pumpAndSettle();
    expect(h.requests.last.url.queryParameters['cohort'], 'all_accounts');
    expect(h.requests.last.headers['authorization'], isNull);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'one consent spans overlapping pages, anchor third, exhaustion and a new statement',
    (tester) async {
      await tester.runAsync(h.login);
      final pair = (await tester.runAsync(ConsensusCrypto.x.newKeyPair))!;
      final peer = await ConsensusCrypto.publicKey(pair);
      final votes = <String>[];
      final ids = ['a', 'b', 'c', 'd', 'e', 'f'];
      h.override = (r) async {
        if (r.url.path.endsWith('/viewer')) {
          return fixture.jsonResponse({
            ...viewer,
            'anchor_slot': 2,
            'answered': votes,
            'queue': ids.where((id) => !votes.contains(id)).take(3).toList(),
          });
        }
        if (r.url.path.endsWith('/response-key')) {
          return fixture.jsonResponse({
            'peer': peer,
            'participant_key': 'user',
            'key_id': 1,
          });
        }
        if (r.method == 'PUT') {
          votes.add(r.url.pathSegments.reversed.elementAt(1));
          if (votes.length == 7) ids.add('new');
          return fixture.jsonResponse({'version': 1});
        }
        return fixture.jsonResponse({
          ...t,
          'statements': [
            (t['statements'] as List).first,
            for (final id in ids)
              {'id': id, 'kind': 'ordinary', 'text': '觀點 $id', 'created': 1},
          ],
        });
      };
      await tester.pumpWidget(screen());
      await tester.pumpAndSettle();
      Future<void> tap(String label) async {
        await tester.ensureVisible(find.text(label));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      await tap('我了解並同意上述作答方式');
      const order = ['a', 'b', 'anchor', 'c', 'd', 'e', 'f', 'new'];
      final agree = find.widgetWithText(FilledButton, '同意');
      await tester.ensureVisible(agree);
      await tester.pumpAndSettle();
      final position = tester.getCenter(agree);
      for (final id in order) {
        expect(find.text(id == 'anchor' ? '立場' : '觀點 $id'), findsOneWidget);
        expect(find.text('已回答 ${votes.length} 個觀點'), findsOneWidget);
        expect(find.text('目前的回應'), findsNothing);
        expect(tester.getCenter(agree), position);
        await tester.tap(agree);
        await tester.pumpAndSettle();
      }
      expect(votes, order);
      expect(find.text('改答'), findsNothing);
      expect(find.text('表態'), findsNothing);
      expect(find.textContaining('目前的觀點都看完了'), findsOneWidget);
      expect(find.text('目前的回應'), findsOneWidget);
      await tap('討論');
      expect(find.text('補充觀點'), findsOneWidget);
      expect(find.text('目前的回應'), findsNothing);
    },
  );

  testWidgets(
    'large type still exposes all three choices on a narrow dark ballot',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.runAsync(h.login);
      h.override = (r) async =>
          fixture.jsonResponse(r.url.path.endsWith('/viewer') ? viewer : t);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: ConsensusScreen(
            service: h.service,
            board: 'general',
            topic: 'topic',
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final label in ['我了解並同意上述作答方式']) {
        await tester.scrollUntilVisible(
          find.text(label).hitTestable(),
          140,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text(label));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }
      for (final label in ['同意', '不同意', '跳過']) {
        await tester.ensureVisible(find.text(label));
        await tester.pumpAndSettle();
        expect(find.text(label).hitTestable(), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'topic consent is opt-in and survives viewing results and returning',
    (tester) async {
      await tester.runAsync(h.login);
      h.override = (r) async => fixture.jsonResponse(
        r.url.path.endsWith('/viewer')
            ? viewer
            : {...t, 'witness_available': true},
      );
      await tester.pumpWidget(screen());
      await tester.pumpAndSettle();
      Future<void> tap(String label) async {
        await tester.ensureVisible(find.text(label));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      final toggle = find.widgetWithText(
        CheckboxListTile,
        '（選填）若我有有效社群見證，同意將本話題的回答納入「已驗證參與者」的匿名彙總。',
      );
      await tester.ensureVisible(toggle);
      expect(tester.widget<CheckboxListTile>(toggle).value, isFalse);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(toggle).value, isTrue);
      await tap('我了解並同意上述作答方式');
      await tap('先看看目前結果');
      await tap('參與');
      expect(tester.widget<CheckboxListTile>(toggle).value, isTrue);
      expect(
        tester
            .widget<CheckboxListTile>(
              find.widgetWithText(CheckboxListTile, '我了解並同意上述作答方式'),
            )
            .value,
        isTrue,
      );
      expect(
        find.ancestor(of: toggle, matching: find.byType(Card)),
        findsNothing,
      );
      await tap('我了解並同意上述作答方式');
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '同意'))
            .onPressed,
        isNull,
      );
    },
  );
  testWidgets(
    'blind answer encrypts, failed retry reuses envelope, no premature progress',
    (tester) async {
      await tester.runAsync(h.login);
      final pair = (await tester.runAsync(ConsensusCrypto.x.newKeyPair))!;
      final peer = await ConsensusCrypto.publicKey(pair);
      final writes = <String>[];
      h.override = (r) async {
        if (r.url.path.endsWith('/viewer')) return fixture.jsonResponse(viewer);
        if (r.url.path.endsWith('/response-key')) {
          return fixture.jsonResponse({
            'peer': peer,
            'participant_key': 'user',
            'key_id': 1,
          });
        }
        if (r.method == 'PUT') {
          writes.add(r.body);
          if (writes.length == 1) {
            return fixture.jsonResponse({
              'code': 'analysis_key_unavailable',
            }, 503);
          }
          return fixture.jsonResponse({'version': 1});
        }
        return fixture.jsonResponse(t);
      };
      await tester.pumpWidget(screen());
      await tester.pumpAndSettle();
      for (final label in ['我了解並同意上述作答方式', '略過立場題（不記錄）', '不同意']) {
        if (label == '不同意') {
          expect(find.bySemanticsLabel(RegExp('公布時段')), findsOneWidget);
          expect(find.bySemanticsLabel('不同意'), findsOneWidget);
        }
        await tester.ensureVisible(find.text(label));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }
      expect(find.text('公布時段'), findsOneWidget);
      expect(find.textContaining('加密服務暫不可用'), findsOneWidget);
      await tester.ensureVisible(find.text('不同意'));
      await tester.tap(find.text('不同意'));
      await tester.pumpAndSettle();
      expect(writes.length, 2);
      expect(writes.first, writes.last);
      expect(jsonDecode(writes.first), isNot(contains('witness_consent')));
      expect(writes.first, isNot(contains('stance')));
      expect(
        await tester.runAsync(
          () => ConsensusCrypto.open(
            pair,
            'topic/s/user/1/1',
            jsonDecode(writes.last)['box'],
          ),
        ),
        1,
      );
      expect(find.text('遠端協作'), findsOneWidget);
    },
  );
  testWidgets('creation preview survives authorization rejection', (
    tester,
  ) async {
    await tester.runAsync(h.login);
    h.override = (r) async => r.method == 'POST'
        ? fixture.jsonResponse({'code': 'board_restricted'}, 403)
        : fixture.jsonResponse({
            'boards': [
              {
                'id': 'general',
                'title': 'Open',
                'min_post_tier': 0,
                'topics': [],
              },
            ],
          });
    await tester.pumpWidget(
      MaterialApp(home: ConsensusScreen(service: h.service)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('發起話題'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '保留標題');
    await tester.scrollUntilVisible(
      find.text('收件天數（1–90）'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(find.widgetWithText(TextField, '收件天數（1–90）'), '5');
    for (final action in ['預覽', '確認公開']) {
      await tester.scrollUntilVisible(
        find.text(action),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(action));
      await tester.pumpAndSettle();
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }
    expect(find.text('權限不足或已禁言'), findsOneWidget);
    expect(find.text('保留標題'), findsWidgets);
  });
}
