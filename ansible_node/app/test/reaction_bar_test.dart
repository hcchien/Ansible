import 'dart:convert';

import 'package:ansible_did/ansible_did.dart';
import 'package:ansible_domain/ansible_domain.dart';
import 'package:ansible_node/services/ops_dispatch_service.dart';
import 'package:ansible_node/widgets/reaction_bar.dart';
import 'package:ansible_store/ansible_store.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Signer implements DidSigner {
  bool fail = false;
  Object? error;
  @override
  Future<Ed25519Signature> sign(List<int> message) async {
    if (error != null) throw error!;
    if (fail) throw StateError('signing cancelled');
    return Ed25519Signature('test-signature');
  }
}

void _testWidgetsWithDatabase(
  String description,
  Future<void> Function(WidgetTester tester, AppDatabase db) body,
) {
  testWidgets(description, (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    try {
      await body(tester, db);
    } finally {
      // addTearDown runs after Flutter checks for pending timers. Dispose here
      // and drain Drift's zero-delay stream cleanup before that check instead.
      try {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(Duration.zero);
      } finally {
        await tester.runAsync(db.close);
      }
    }
  });
}

void main() {
  _testWidgetsWithDatabase(
    'reply selects switches removes and reselects one signed reaction',
    (tester, db) async {
      final signer = _Signer();
      final queue = DriftOpsQueueRepository(db);
      final repo = DriftReactionRepository(db);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(splashFactory: NoSplash.splashFactory),
          home: Scaffold(
            body: ReactionBar(
              db: db,
              targetId: 'reply',
              targetType: TargetType.post,
              localDid: 'did:test:me',
              opsDispatchService: OpsDispatchService(
                repository: queue,
                signer: signer,
              ),
              onFlushPendingOps: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> choose(String emoji) async {
        await tester.tap(find.byType(IconButton).first);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ChoiceChip, emoji));
        await tester.pumpAndSettle();
      }

      await choose('😄');
      var rows = await repo.listByTarget('post', 'reply');
      expect(rows.single.reactionType, ReactionType.happy);
      final id = rows.single.id;
      await choose('❤️');
      rows = await repo.listByTarget('post', 'reply');
      expect(rows.single.id, id);
      expect(rows.single.reactionType, ReactionType.heart);
      await choose('😠');
      rows = await repo.listByTarget('post', 'reply');
      expect(rows.single.id, id);
      expect(rows.single.reactionType, ReactionType.angry);
      await tester.tap(find.byType(IconButton).first);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, '😠'));
      await tester.pumpAndSettle();
      expect(await repo.listByTarget('post', 'reply'), isEmpty);
      await choose('😢');
      expect(
        (await repo.listByTarget('post', 'reply')).single.reactionType,
        ReactionType.sad,
      );
      final ops = await queue.listAll();
      expect(ops.map((o) => o.opType).toList(), [
        'insert',
        'update',
        'update',
        'delete',
        'insert',
      ]);
      for (final op in ops) {
        final payload = jsonDecode(utf8.decode(base64Decode(op.payload)));
        expect(payload['targetType'], 'post');
        expect(payload['targetId'], 'reply');
      }
      signer.fail = true;
      await choose('👍');
      expect(
        (await repo.listByTarget('post', 'reply')).single.reactionType,
        ReactionType.sad,
      );
      expect((await queue.listAll()).length, 5);
      expect(find.textContaining('無法簽署反應（R2-S2）'), findsOneWidget);
      signer.fail = false;
      signer.error = PlatformException(
        code: 'Unexpected security result code',
        details: -25308,
      );
      await tester.pump(const Duration(seconds: 5));
      await choose('👍');
      expect(find.textContaining('R2-K-25308'), findsOneWidget);
      expect((await queue.listAll()).length, 5);
      signer.error = PlatformException(
        code: 'hardware_key_failed',
        message: 'Identity key not found',
      );
      await tester.pump(const Duration(seconds: 5));
      await choose('👍');
      expect(find.textContaining('找不到此裝置的身分金鑰'), findsOneWidget);
      expect((await queue.listAll()).length, 5);
      expect(
        (await repo.listByTarget('post', 'reply')).single.reactionType,
        ReactionType.sad,
      );
      signer.error = null;
      await tester.pump(const Duration(seconds: 5));
      await choose('👍');
      expect(
        (await repo.listByTarget('post', 'reply')).single.reactionType,
        ReactionType.thumbsUp,
      );
      expect(await queue.listAll(), hasLength(6));
    },
  );

  _testWidgetsWithDatabase('sync failure retains the signed local reaction', (
    tester,
    db,
  ) async {
    final queue = DriftOpsQueueRepository(db);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        home: Scaffold(
          body: ReactionBar(
            db: db,
            targetId: 'reply',
            targetType: TargetType.post,
            localDid: 'did:test:me',
            opsDispatchService: OpsDispatchService(
              repository: queue,
              signer: _Signer(),
            ),
            onFlushPendingOps: () async => throw StateError('sync failed'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(IconButton).first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '❤️'));
    await tester.pumpAndSettle();
    expect(
      (await DriftReactionRepository(
        db,
      ).listByTarget('post', 'reply')).single.reactionType,
      ReactionType.heart,
    );
    final queued = await queue.listAll();
    expect(queued, hasLength(1));
    expect(queued.single.signature, 'test-signature');
    expect(queued.single.status, 'pending');
    expect(find.textContaining('反應已保存在本機'), findsOneWidget);
  });

  _testWidgetsWithDatabase(
    'reopened reply keeps a signed deletion over a stale AppView copy',
    (tester, db) async {
      final op = CrdtOpBuilder.deleteReaction(
        authorDid: 'did:test:me',
        entityId: 'old',
        targetType: 'post',
        targetId: 'reply',
      );
      await DriftOpsQueueRepository(db)
          .enqueue(op.copyWith(signature: 'signed', status: 'sent'));
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(splashFactory: NoSplash.splashFactory),
          home: Scaffold(
            body: ReactionBar(
              db: db,
              targetId: 'reply',
              targetType: TargetType.post,
              localDid: 'did:test:me',
              remoteItems: const [
                AppViewTimelineItem(
                  entityType: 'reaction',
                  entityId: 'old',
                  authorDid: 'did:test:me',
                  payload: {
                    'targetType': 'post',
                    'targetId': 'reply',
                    'reactionType': 'angry',
                  },
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('0'), findsOneWidget);
      expect(find.byIcon(Icons.favorite_border), findsOneWidget);
    },
  );

  _testWidgetsWithDatabase(
    'reaction types fit mobile and expand into attributable groups',
    (tester, db) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final remote = [
        for (final type in ReactionType.values)
          AppViewTimelineItem(
            entityType: 'reaction',
            entityId: type.name,
            authorDid: 'did:test:${type.name}',
            payload: {
              'targetType': 'post',
              'targetId': 'reply',
              'reactionType': type.name,
            },
          ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(splashFactory: NoSplash.splashFactory),
          home: Scaffold(
            body: Row(
              children: [
                ReactionBar(
                  db: db,
                  targetId: 'reply',
                  targetType: TargetType.post,
                  remoteItems: remote,
                ),
                const SizedBox(width: 22),
                const Icon(Icons.comment),
                const SizedBox(width: 22),
                const Icon(Icons.repeat),
                const Spacer(),
                const Icon(Icons.share),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byType(TextButton));
      await tester.pumpAndSettle();
      for (final type in ReactionType.values) {
        await tester.scrollUntilVisible(
          find.byKey(ValueKey('reaction_person_did:test:${type.name}')),
          100,
          scrollable: find.byType(Scrollable).last,
        );
        expect(
          find.byKey(ValueKey('reaction_person_did:test:${type.name}')),
          findsOneWidget,
        );
      }
    },
  );
}
