import 'dart:async';
import 'dart:convert';

import 'package:ansible_domain/ansible_domain.dart';
import 'package:ansible_node/screens/deliberation_highlights.dart';
import 'package:ansible_node/screens/v3_thin_client_shell.dart';
import 'package:ansible_node/screens/v3_verification_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'v3_native_lifecycle_test.dart' as fixture;

const item = AppViewTimelineItem(
  entityType: 'note',
  entityId: 'one',
  authorDid: fixture.alice,
  payload: {'content': 'Posts before statistics'},
  engagementLoaded: false,
);
final raw = <String, dynamic>{
  'entity_type': 'note',
  'entity_id': 'one',
  'author_did': fixture.alice,
  'payload': {'content': 'Posts before statistics'},
  'engagement_loaded': false,
};
final stats = <String, dynamic>{
  'entity_type': 'note',
  'entity_id': 'one',
  'reaction_count': 3,
  'comment_count': 7,
  'my_reaction': {
    'id': 'mine',
    'revision': 'pub',
    'authorDid': fixture.alice,
    'reactionType': 'happy',
  },
};

void main() {
  for (final count in [3, 7]) {
    testWidgets('topic lists follow up to five posts in a feed of $count', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 3500));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final h = fixture.Harness();
      h.override = (r) async {
        if (r.url.path == '/api/v1/explore') {
          return fixture.jsonResponse({
            'items': [
              for (var i = 1; i <= count; i++)
                {
                  ...raw,
                  'entity_id': 'item-$i',
                  'payload': {'content': 'Entry $i'},
                },
            ],
          });
        }
        if (r.url.path == '/api/v3/deliberations/highlights') {
          return fixture.jsonResponse({
            'enabled': true,
            'latest': [{'id': '00000000-0000-4000-8000-000000000001', 'title': 'Latest topic', 'prompt': 'Question'}],
            'hot': [{'id': '00000000-0000-4000-8000-000000000001', 'title': 'Latest topic'}, {'id': '00000000-0000-4000-8000-000000000002', 'title': 'Hot topic'}],
          });
        }
        if (r.url.path == '/api/v3/deliberations/featured') {
          return fixture.jsonResponse({'boards': [
            {'id': 'elix:public', 'standalone': true, 'scope': 'public', 'topics': [
              {'id': '00000000-0000-4000-8000-000000000001', 'title': 'Latest topic', 'status': 'collecting', 'created': 2},
              {'id': '00000000-0000-4000-8000-000000000002', 'title': 'Hot topic', 'status': 'collecting', 'created': 1},
            ]},
          ]});
        }
        return null;
      };
      await tester.pumpWidget(
        V3ThinClientApp(service: h.service, locale: const Locale('en')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Latest topic'), findsOneWidget);
      expect(find.text('Hot topic'), findsOneWidget);
      expect(find.byKey(const Key('v3_featured_consensus')), findsNothing);
      for (final label in ['Latest', 'Popular']) {
        final y = tester
            .getTopLeft(
              find.descendant(
                of: find.byType(DeliberationHighlights),
                matching: find.text(label),
              ),
            )
            .dy;
        expect(
          y,
          greaterThan(
            tester
                .getBottomLeft(find.text('Entry ${count < 5 ? count : 5}'))
                .dy,
          ),
        );
        if (count > 5) {
          expect(y, lessThan(tester.getTopLeft(find.text('Entry 6')).dy));
        }
      }
      await tester.pumpWidget(const SizedBox());
      h.dispose();
    });
  }

  testWidgets(
    'feed paints before stalled boards and stats, then hydrates one batch',
    (tester) async {
      final h = fixture.Harness();
      final boards = Completer<http.Response>();
      final engagement = Completer<http.Response>();
      h.override = (r) async {
        if (r.url.path == '/api/v1/explore') {
          return fixture.jsonResponse({
            'items': [raw],
          });
        }
        if (r.url.path.contains('/boards')) return boards.future;
        if (r.url.path == '/api/v1/engagement') return engagement.future;
        return null;
      };
      await tester.pumpWidget(
        V3ThinClientApp(service: h.service, locale: const Locale('en')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Posts before statistics'), findsOneWidget);
      expect(find.text('–'), findsNWidgets(2));
      expect(boards.isCompleted, isFalse);
      final reads = h.requests
          .where((r) => r.url.path == '/api/v1/engagement')
          .toList();
      expect(reads.length, 1);
      expect(jsonDecode(reads.single.body)['targets'], [
        {'entity_type': 'note', 'entity_id': 'one'},
      ]);
      expect(
        h.requests
            .firstWhere((r) => r.url.path == '/api/v1/explore')
            .url
            .queryParameters['include_engagement'],
        'false',
      );
      engagement.complete(
        fixture.jsonResponse({
          'items': [stats],
        }),
      );
      await tester.pumpAndSettle();
      expect(find.text('3'), findsOneWidget);
      expect(find.text('7'), findsOneWidget);
      expect(find.text('Posts before statistics'), findsOneWidget);
      boards.complete(fixture.jsonResponse({'boards': []}));
      await h.service.fetchBoardFeed(boardId: 'board');
      expect(
        h.requests
            .lastWhere((r) => r.url.path == '/api/v1/board-feed')
            .url
            .queryParameters['roots_only'],
        'true',
      );
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      h.dispose();
      await tester.pumpAndSettle();
    },
  );

  test('late viewer selection is discarded after account changes', () async {
    final h = fixture.Harness();
    await h.login();
    final response = Completer<http.Response>();
    h.override = (r) async =>
        r.url.path == '/api/v1/engagement' ? response.future : null;
    final pending = h.service.fetchEngagement([item]);
    final checked = expectLater(pending, throwsStateError);
    h.did = fixture.bob;
    await h.login();
    response.complete(
      fixture.jsonResponse({
        'items': [stats],
      }),
    );
    await checked;
    h.dispose();
  });

  test('late statistics cannot replace a newer signed reaction', () async {
    final h = fixture.Harness();
    await h.login();
    final response = Completer<http.Response>();
    h.override = (r) async =>
        r.url.path == '/api/v1/engagement' ? response.future : null;
    final pending = h.service.fetchEngagement([item]);
    final checked = expectLater(pending, throwsStateError);
    await h.service.setReaction(target: item, reactionType: 'happy');
    response.complete(
      fixture.jsonResponse({
        'items': [stats],
      }),
    );
    await checked;
    h.dispose();
  });

  test(
    'large visible sets are chunked into bounded requests, never per card',
    () async {
      final h = fixture.Harness();
      final sizes = <int>[];
      h.override = (r) async {
        if (r.url.path != '/api/v1/engagement') return null;
        final targets = jsonDecode(r.body)['targets'] as List;
        sizes.add(targets.length);
        return fixture.jsonResponse({
          'items': targets
              .map((t) => {...t, 'reaction_count': 1, 'comment_count': 0})
              .toList(),
        });
      };
      final items = List.generate(
        201,
        (i) => AppViewTimelineItem(
          entityType: 'note',
          entityId: '$i',
          authorDid: fixture.alice,
          payload: const {},
          engagementLoaded: false,
        ),
      );
      final loaded = await h.service.fetchEngagement(items);
      expect(sizes, [100, 100, 1]);
      expect(
        loaded.every((i) => i.engagementLoaded && i.reactionCount == 1),
        isTrue,
      );
      h.dispose();
    },
  );

  testWidgets('stats failure leaves readable posts and unknown counts', (
    tester,
  ) async {
    final h = fixture.Harness();
    h.override = (r) async {
      if (r.url.path == '/api/v1/explore') {
        return fixture.jsonResponse({
          'items': [raw],
        });
      }
      if (r.url.path == '/api/v1/engagement') return http.Response('{}', 503);
      return null;
    };
    await tester.pumpWidget(
      V3ThinClientApp(service: h.service, locale: const Locale('en')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Posts before statistics'), findsOneWidget);
    expect(find.text('–'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    h.dispose();
    await tester.pumpAndSettle();
  });
  testWidgets('detail shows root before replies and loads one page on demand', (
    tester,
  ) async {
    final h = fixture.Harness();
    final first = Completer<http.Response>();
    var pages = 0;
    h.override = (r) async {
      if (r.url.path == '/api/v1/thread/one') {
        pages++;
        expect(r.url.queryParameters['content_only'], 'true');
        expect(r.url.queryParameters['include_engagement'], 'false');
        if (pages == 1) return first.future;
        expect(r.url.queryParameters['cursor'], '50');
        return fixture.jsonResponse({
          'items': [
            {
              ...raw,
              'entity_type': 'post',
              'entity_id': 'reply-two',
              'payload': {'content': 'Second reply'},
            },
          ],
          'has_more': false,
        });
      }
      return null;
    };
    await tester.pumpWidget(
      MaterialApp(
        home: V3ThreadDetailScreen(service: h.service, thread: item),
      ),
    );
    await tester.pump();
    expect(find.text('Posts before statistics'), findsOneWidget);
    expect(pages, 1);
    first.complete(
      fixture.jsonResponse({
        'items': [
          {
            ...raw,
            'entity_type': 'post',
            'entity_id': 'reply-one',
            'payload': {'content': 'First reply'},
          },
        ],
        'has_more': true,
        'next_cursor': 50,
      }),
    );
    await tester.pumpAndSettle();
    expect(pages, 1);
    expect(find.text('First reply'), findsOneWidget);
    final more = find.text('載入更多回覆');
    await tester.scrollUntilVisible(
      more,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(pages, 2);
    await tester.scrollUntilVisible(
      find.text('Second reply'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Second reply'), findsOneWidget);
    expect(more, findsNothing);
    await tester.pumpWidget(const SizedBox());
    h.dispose();
    await tester.pumpAndSettle();
  });
}
