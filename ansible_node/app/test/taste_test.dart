import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:ansible_node/screens/taste_screen.dart';
import 'package:ansible_node/screens/companions_screen.dart';

import 'v3_native_lifecycle_test.dart' as fixture;

import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:ansible_node/services/taste.dart';

import 'package:ansible_node/services/taste_assist.dart';

void main() {
  final Map models = jsonDecode(
    File('../../ansible_relay/phoenix/priv/taste_examples.json')
        .readAsStringSync(),
  );
  final List examples = jsonDecode(
    File('../../tools/taste/assist.json').readAsStringSync(),
  );
  for (final (i, c) in examples.indexed) {
    test('local evidence $i', () {
      expect(suggestTaste(c[1], models[c[0]]), c[2]);
      expect(suggestTaste(c[1], null), isEmpty);
    });
  }
  final List catalogs = jsonDecode(
    File('../../tools/elix_p4/catalog.json').readAsStringSync(),
  );
  for (final List scenario in catalogs) {
    final [domain, target, sibling, family] = scenario;
    test('P4 $domain excludes related items and expired consent', () {
      final ids = [target, sibling, 'one', 'two', 'three', 'four', 'five'];
      final rows = [
        for (final (at, id) in ids.indexed)
          <String, dynamic>{
            'domain': domain,
            'item_id': id,
            'at': at,
            'author': 'a',
            'experienced': true,
            'matching_opt_in': true,
            'sentiment': 'like',
            'disclosure': 'self',
            'confirmed_aspects': {},
            'post_id': id,
            'version': 1,
          },
      ];
      List<Comparison> run(List reviews) => compareTaste(
        domain: domain,
        target: target,
        reviews: reviews,
        items: [
          for (final (index, id) in ids.indexed)
            {
              'domain': domain,
              'item_id': id,
              'family': index < 2 ? family : id,
            },
        ],
        reader: {for (final row in rows) row['item_id']: row},
      );
      final short = run([
        ...rows.take(6),
        {...rows.last, 'domain': 'film'},
      ]).single;
      expect((short.n, short.kind), (4, 'short'));
      final near = run(rows).single;
      expect((near.n, near.kind), (5, 'near'));
      for (final change in [
        {'matching_opt_in': false},
        {'disclosure': 'paid'},
        {'experienced': false},
      ]) {
        expect(
          run([
            ...rows,
            {...rows.first, ...change, 'version': 2, 'at': 20},
          ]),
          isEmpty,
        );
      }
    });
  }
  final List items = jsonDecode(
    File('../../ansible_relay/phoenix/priv/taste.json').readAsStringSync(),
  );
  final List cases = jsonDecode(
    File('../../tools/taste/cases.json').readAsStringSync(),
  );
  for (final (i, c) in cases.indexed) {
    test('Taste comparison $i', () {
      for (final reviews in [
        c['reviews'],
        (c['reviews'] as List).reversed.toList(),
      ]) {
        final x = compareTaste(
          domain: c['domain'],
          items: items,
          reviews: reviews,
          reader: c['reader'],
          target: c['target'],
        ).single;
        expect({'n': x.n, 'm': x.m, 'kind': x.kind}, c['expected']);
        expect(
          compareTaste(
            domain: c['domain'],
            items: items,
            reviews: reviews,
            reader: c['reader'],
            blocked: {x.author},
          ),
          isEmpty,
        );
      }
    });
  }
  test('one hundred rewrites cannot add evidence or invent a reason', () {
    final c = cases.first;
    final r = c['reviews'][0];
    final x = compareTaste(
      domain: 'food',
      items: items,
      reader: c['reader'],
      reviews: [
        for (int i = 1; i <= 100; i++)
          {
            ...r as Map<String, dynamic>,
            'confirmed_aspects': {'flavor': 'like'},
            'version': i,
            'at': i,
          },
      ],
    ).single;
    expect(x.n, 1);
    expect(x.evidence.single['reasons'], isEmpty);
  });
  testWidgets(
    'single public activity requires explicit confirmation and permits exit',
    (tester) async {
      final h = (await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        final app = fixture.Harness();
        await app.login();
        return app;
      }))!;
      addTearDown(h.dispose);
      final writes = <String>[];
      h.override = (r) async {
        if (r.method == 'POST') {
          final body = jsonDecode(r.body);
          expect(body['consent'], true);
          writes.add(body['action']);
          return fixture.jsonResponse({'version': writes.length});
        }
        return fixture.jsonResponse({
          'version': writes.length,
          'revision': 1,
          'author': 'other',
          'now': 12,
          'event': {
            'day': '2026-12-21',
            'until': 500,
            'area': '北部',
            'period': '晚上',
            'domain': 'film',
            'members': {
              if (writes.length == 1)
                h.service.account!.did: {'handle': 'me', 'confirmed': false},
            },
          },
        });
      };
      await tester.pumpWidget(
        MaterialApp(
          home: CompanionsScreen(
            service: h.service,
            board: 'general',
            post: 'p1',
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final label in ['公開表達參加意願', '退出活動']) {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(writes.length, label == '退出活動' ? 1 : 0);
        await tester.tap(find.text('確認'));
        await tester.pumpAndSettle();
        if (writes.length == 1) {
          expect(find.textContaining('等待主辦人確認'), findsOneWidget);
        }
      }
      expect(writes, ['join', 'leave']);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('author applies only one quote without a network request', (
    tester,
  ) async {
    final h = (await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      final fixtureApp = fixture.Harness();
      await fixtureApp.login();
      return fixtureApp;
    }))!;
    addTearDown(h.dispose);
    h.override = (r) async => fixture.jsonResponse(
      r.url.path.endsWith('candidates')
          ? {
              'items': items.where((i) => i['domain'] == 'food').toList(),
              'complete': true,
              'catalog_version': 1,
              'reviews': [],
              'assist': models['food'],
            }
          : {
              'author': h.service.account!.did,
              'audit': [],
              'version': 0,
              'revision': 1,
            },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: TasteScreen(service: h.service, board: 'general', post: 'p1'),
      ),
    );
    await tester.pumpAndSettle();
    final count = h.requests.length;
    await tester.tap(find.text('讓這篇心得參與品味配對'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '魚很新鮮，可惜太吵');
    for (final text in ['幫我整理這篇心得', '採用', '略過建議']) {
      final target = find.text(text).first;
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }
    final values = tester
        .widgetList<DropdownButton<String>>(find.byType(DropdownButton<String>))
        .map((w) => w.value);
    expect(values.where((v) => v == 'like'), hasLength(1));
    expect(values, isNot(contains('dislike')));
    expect(h.requests.length, count);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('narrow large text retains labeled preference controls', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final h = fixture.Harness();
    addTearDown(h.dispose);
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    h.override = (r) async => fixture.jsonResponse(
      r.url.path.endsWith('candidates')
          ? {
              'complete': true,
              'catalog_version': 1,
              'items': [items.first],
              'reviews': [],
            }
          : {'author': 'Alice', 'version': 0, 'revision': 1, 'audit': []},
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: TasteScreen(service: h.service, board: 'general', post: 'p1'),
      ),
    );
    await tester.pumpAndSettle();
    final button = find.text('啟用本機配對');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('補選或修正我的品味'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('補選或修正我的品味'));
    await tester.pumpAndSettle();
    expect(find.text('搜尋名稱或分店'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('guest opts in without sending preferences', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final h = fixture.Harness();
    addTearDown(h.dispose);
    final c = cases.first;
    h.override = (r) async => fixture.jsonResponse(
      r.url.path.endsWith('candidates')
          ? {
              'items': items.where((i) => i['domain'] == 'food').toList(),
              'complete': true,
              'catalog_version': 1,
              'reviews': [
                for (final row in c['reviews'])
                  {...row as Map, 'title': '原文', 'handle': 'Alice', 'likes': 0},
              ],
            }
          : {'author': 'Alice', 'audit': [], 'version': 0, 'revision': 1},
    );
    await tester.pumpWidget(
      MaterialApp(
        home: TasteScreen(service: h.service, board: 'general', post: 'p1'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('共同經驗不足'), findsNothing);
    await tester.tap(find.text('啟用本機配對'));
    await tester.pumpAndSettle();
    expect(find.text('共同經驗不足'), findsOneWidget);
    await tester.tap(find.text('補選或修正我的品味'));
    await tester.pumpAndSettle();
    DropdownButton<String> selection(String first) => tester
        .widgetList<DropdownButton<String>>(find.byType(DropdownButton<String>))
        .firstWhere((w) => w.items!.first.value == first);
    Future<void> choose(String first, String value) async {
      selection(first).onChanged!(value);
      await tester.pumpAndSettle();
    }

    await choose('skip', 'like');
    await choose('', 'dislike');
    expect(selection('').value, 'dislike');
    await choose('skip', 'none');
    await choose('skip', 'like');
    expect(selection('').value, '');
    // Check the last visible frame before the OS stops rendering.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    expect(find.text('請重新連線確認公開授權'), findsOneWidget);
    expect(find.text('補選或修正我的品味'), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('啟用本機配對'), findsOneWidget);
    expect(
      h.requests.every(
        (r) => r.method == 'GET' && ['', 'domain=food'].contains(r.url.query),
      ),
      isTrue,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
