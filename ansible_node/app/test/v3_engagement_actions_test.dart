import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ansible_node/services/terms_acceptance_store.dart';

import 'dart:convert';

import 'package:ansible_domain/ansible_domain.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ansible_node/widgets/v3_reaction_actions.dart';
import 'package:ansible_node/screens/v3_reply_composer.dart';
import 'package:ansible_node/screens/v3_verification_widgets.dart';

import 'v3_native_lifecycle_test.dart' as fixture;

const item = AppViewTimelineItem(
  entityType: 'note',
  entityId: 'note',
  authorDid: fixture.alice,
  payload: {'content': 'A note'},
  reactionCount: 2,
  commentCount: 7,
);
void main() {
  setUp(
    () => SharedPreferences.setMockInitialValues({
      TermsAcceptanceStore.preferenceKey: TermsAcceptanceStore.currentVersion,
    }),
  );
  testWidgets(
    'V3 select switch cancel reselect uses signed current revisions',
    (tester) async {
      final h = fixture.Harness();
      await h.login();
      var revision = 0;
      h.override = (request) async {
        if (request.url.path.startsWith('/api/v3/content')) {
          revision++;
          return fixture.jsonResponse({
            'accepted': true,
            'publication_id': 'pub-$revision',
            'entity_id': 'mine',
            'entity_type': 'reaction',
            'author_did': fixture.alice,
            'revision': revision,
            'sequence': revision,
            'custody_class': 'hosted_custody',
          });
        }
        return null;
      };
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: V3ReactionActions(
              item: item,
              service: h.service,
              onReply: () {},
            ),
          ),
        ),
      );
      Future<void> choose(String emoji) async {
        await tester.tap(find.byKey(const Key('v3_reaction_note')));
        await tester.pumpAndSettle();
        expect(find.byType(PopupMenuItem<String>), findsNWidgets(4));
        expect(find.text('Remove my reaction'), findsNothing);
        await tester.tap(
          find.descendant(
            of: find.byType(PopupMenuItem<String>),
            matching: find.text(emoji),
          ),
        );
        await tester.pumpAndSettle();
      }

      expect(find.text('2'), findsOneWidget);
      expect(find.text('7'), findsOneWidget);
      await choose('😄');
      expect(find.text('3'), findsOneWidget);
      await choose('😠');
      expect(find.text('3'), findsOneWidget);
      await choose('😠');
      expect(find.text('2'), findsOneWidget);
      await choose('😄');
      expect(find.text('3'), findsOneWidget);
      final writes = h.requests
          .where((r) => r.url.path.startsWith('/api/v3/content'))
          .toList();
      expect(writes.map((r) => r.method), ['POST', 'PATCH', 'DELETE', 'POST']);
      expect(jsonDecode(writes[1].body)['expected_revision'], 'pub-1');
      expect(jsonDecode(writes[2].body)['expected_revision'], 'pub-2');
      expect(jsonDecode(writes[1].body)['payload']['reactionType'], 'angry');
      expect(
        writes.every(
          (r) => r.headers['authorization']?.startsWith('Bearer ') == true,
        ),
        isTrue,
      );
      await tester.pumpWidget(const SizedBox());
      h.dispose();
      await tester.pumpAndSettle();
    },
  );
  test(
    'viewer hints and server aggregate/selection survive every read surface',
    () async {
      final h = fixture.Harness();
      await h.login();
      h.override = (r) async => r.url.path.startsWith('/api/v1/')
          ? fixture.jsonResponse({
              'items': [
                {
                  'entity_type': 'note',
                  'entity_id': 'note',
                  'author_did': fixture.alice,
                  'payload': {},
                  'reaction_count': 4,
                  'comment_count': 9,
                  'my_reaction': {
                    'id': 'mine',
                    'revision': 'current',
                    'authorDid': fixture.alice,
                    'reactionType': 'happy',
                  },
                },
              ],
            })
          : null;
      for (final page in [
        await h.service.fetchExploreFeed(),
        await h.service.fetchBoardFeed(boardId: 'b'),
        await h.service.fetchThread('note'),
        await h.service.search(query: 'note'),
      ]) {
        expect(page.items.single.reactionCount, 4);
        expect(page.items.single.commentCount, 9);
        expect(page.items.single.myReaction?['revision'], 'current');
      }
      final reads = h.requests.where(
        (r) => r.url.path.startsWith('/api/v1/') && r.method == 'GET',
      );
      expect(reads.length, 4);
      expect(
        reads.every((r) => r.url.queryParameters['viewer'] == fixture.alice),
        isTrue,
      );
      h.dispose();
    },
  );
  testWidgets('failed reaction keeps count and selection', (tester) async {
    final h = fixture.Harness();
    await h.login();
    h.override = (r) async => r.url.path.startsWith('/api/v3/content')
        ? fixture.jsonResponse({'error': 'revision_conflict'}, 409)
        : null;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: V3ReactionActions(item: item, service: h.service),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('v3_reaction_note')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('😄'));
    await tester.pumpAndSettle();
    expect(find.text('2'), findsOneWidget);
    expect(find.text('3'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    h.dispose();
    await tester.pumpAndSettle();
  });
  testWidgets(
    'detail shows inline reply and publishes only after explicit submit',
    (tester) async {
      final h = fixture.Harness();
      await h.login();
      await tester.pumpWidget(
        MaterialApp(
          home: V3ThreadDetailScreen(service: h.service, thread: item),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('v3_reply_body')), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      final input = tester.widget<TextField>(
        find.byKey(const Key('v3_reply_body')),
      );
      expect(input.focusNode!.hasFocus, isFalse);
      await tester.enterText(find.byKey(const Key('v3_reply_body')), 'A reply');
      expect(
        h.requests.where((r) => r.url.path.startsWith('/api/v3/content')),
        isEmpty,
      );
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('v3_publish_reply')));
      await tester.tap(find.byKey(const Key('v3_publish_reply')));
      await tester.pumpAndSettle();
      final write = h.requests.lastWhere(
        (r) => r.url.path.startsWith('/api/v3/content'),
      );
      expect(jsonDecode(write.body)['payload']['threadId'], 'note');
      expect(jsonDecode(write.body)['payload']['content'], 'A reply');
      expect(find.byType(V3ThreadDetailScreen), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('v3_reply_body')))
            .controller!
            .text,
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox());
      h.dispose();
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'inline reply preserves rejected draft and clears on account switch',
    (tester) async {
      final h = fixture.Harness();
      await h.login();
      h.override = (r) async => r.url.path.startsWith('/api/v3/content')
          ? fixture.jsonResponse({
              'error': 'posting_requires_verification',
            }, 403)
          : null;
      await tester.pumpWidget(
        MaterialApp(
          home: V3ThreadDetailScreen(service: h.service, thread: item),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('v3_reply_body')),
        'Keep this draft',
      );
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('v3_publish_reply')));
      await tester.tap(find.byKey(const Key('v3_publish_reply')));
      await tester.pumpAndSettle();
      expect(find.text('Keep this draft'), findsOneWidget);
      expect(
        find.textContaining('posting_requires_verification'),
        findsOneWidget,
      );
      h.did = fixture.bob;
      await h.login();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('v3_reply_body')))
            .controller!
            .text,
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox());
      h.dispose();
      await tester.pumpAndSettle();
    },
  );

  testWidgets('guest and locked detail never expose an inline editor', (
    tester,
  ) async {
    final h = fixture.Harness();
    await tester.pumpWidget(
      MaterialApp(
        home: V3ThreadDetailScreen(service: h.service, thread: item),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('v3_reply_body')), findsNothing);
    await h.login();
    await tester.pumpWidget(
      MaterialApp(
        home: V3ThreadDetailScreen(
          key: const Key('locked'),
          service: h.service,
          thread: const AppViewTimelineItem(
            entityType: 'thread',
            entityId: 'locked',
            authorDid: fixture.alice,
            payload: {'content': 'Locked thread', 'locked': true},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('v3_reply_body')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    h.dispose();
    await tester.pumpAndSettle();
  });

  testWidgets('reply dialog guards unsent text on cancel and back', (
    tester,
  ) async {
    final h = fixture.Harness();
    await h.login();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) =>
                    V3ReplyComposer(service: h.service, target: item),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('v3_reply_body'));
    final send = find.byKey(const Key('v3_publish_reply'));
    await tester.enterText(field, '  ');
    await tester.pump();
    expect(tester.widget<FilledButton>(send).onPressed, isNull);
    await tester.enterText(field, 'Do not lose this');
    await tester.pump();
    expect(tester.widget<FilledButton>(send).onPressed, isNotNull);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('繼續撰寫'));
    await tester.pumpAndSettle();
    expect(find.text('Do not lose this'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('v3_discard_draft')));
    await tester.pumpAndSettle();
    expect(field, findsNothing);
    await tester.pumpWidget(const SizedBox());
    h.dispose();
  });

  testWidgets('reply draft cannot publish under a switched account', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final h = fixture.Harness();
    await h.login();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: V3ReplyComposer(service: h.service, target: item),
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const Key('v3_reply_body')),
      'Alice draft',
    );
    h.did = fixture.bob;
    await h.login();
    await tester.tap(find.byKey(const Key('v3_publish_reply')));
    await tester.pumpAndSettle();
    expect(
      h.requests.where((r) => r.url.path.startsWith('/api/v3/content')),
      isEmpty,
    );
    expect(find.text('Alice draft'), findsNothing);
    expect(find.byKey(const Key('v3_publish_reply')), findsNothing);
    expect(
      await h.service.localDraftStore.listForAccount(fixture.bob),
      isEmpty,
    );
    expect(
      (await h.service.localDraftStore.listForAccount(fixture.alice))
          .single
          .body,
      'Alice draft',
    );
    h.did = fixture.alice;
    await h.login();
    await tester.pumpAndSettle();
    expect(find.text('Alice draft'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    h.dispose();
    await tester.pumpAndSettle();
  });
}
