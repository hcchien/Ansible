import 'dart:async';

import 'package:ansible_did/ansible_did.dart';
import 'package:ansible_node/screens/posts_view_screen.dart';
import 'package:ansible_node/services/ops_dispatch_service.dart';
import 'package:ansible_store/ansible_store.dart';
import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _PendingSigner implements DidSigner {
  final Completer<Ed25519Signature> result = Completer<Ed25519Signature>();
  @override
  Future<Ed25519Signature> sign(List<int> message) => result.future;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('reply appears locally while signing is still pending', (
    tester,
  ) async {
    final db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    addTearDown(db.close);
    final now = DateTime.utc(2026, 1, 1);
    final thread = Thread(
      id: 'thread',
      boardId: 'board',
      title: 'Thread',
      authorId: 'did:plc:author',
      createdAt: now,
      updatedAt: now,
    );
    await DriftThreadRepository(db).create(thread);
    await DriftPostRepository(db).create(
      Post(
        id: 'opening',
        threadId: thread.id,
        boardId: thread.boardId,
        authorId: thread.authorId,
        content: 'Opening',
        createdAt: now,
        updatedAt: now,
        lastEditAt: now,
      ),
    );
    final signer = _PendingSigner();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        home: PostsViewScreen(
          db: db,
          thread: thread,
          authorDid: 'did:plc:me',
          opsDispatchService: OpsDispatchService(
            repository: DriftOpsQueueRepository(db),
            signer: signer,
          ),
          onFlushPendingOps: () async {},
        ),
      ),
    );
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.byKey(const Key('new_post_button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('post_composer_body_field')),
      'My reply',
    );
    await tester.tap(find.byKey(const Key('post_composer_done_button')));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('My reply'), findsOneWidget);
    expect(find.textContaining('本機儲存，尚未簽署'), findsOneWidget);
    expect(
      (await DriftPostRepository(db).list(threadId: thread.id))
          .last
          .signatureVerified,
      isFalse,
    );
    signer.result.complete(const Ed25519Signature('test-signature'));
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(
      (await DriftPostRepository(db).list(threadId: thread.id))
          .last
          .signatureVerified,
      isTrue,
    );
    await tester.tap(find.byIcon(Icons.more_horiz).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('刪除').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('刪除').last);
    await tester.pumpAndSettle();
    expect(find.text('My reply'), findsNothing);
    expect(
      (await DriftPostRepository(db).list(threadId: thread.id)).last.isDeleted,
      isTrue,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        home: PostsViewScreen(db: db, thread: thread, authorDid: 'did:plc:me'),
      ),
    );
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('My reply'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('deleting a reply waiting for signing preserves its tombstone', (
    tester,
  ) async {
    final db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    addTearDown(db.close);
    final now = DateTime.utc(2026, 1, 1);
    final thread = Thread(
      id: 'thread',
      boardId: 'board',
      title: 'Thread',
      authorId: 'did:plc:author',
      createdAt: now,
      updatedAt: now,
    );
    await DriftThreadRepository(db).create(thread);
    await DriftPostRepository(db).create(
      Post(
        id: 'opening',
        threadId: thread.id,
        boardId: thread.boardId,
        authorId: thread.authorId,
        content: 'Opening',
        createdAt: now,
        updatedAt: now,
        lastEditAt: now,
      ),
    );
    final signer = _PendingSigner();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        home: PostsViewScreen(
          db: db,
          thread: thread,
          authorDid: 'did:plc:me',
          opsDispatchService: OpsDispatchService(
            repository: DriftOpsQueueRepository(db),
            signer: signer,
          ),
          onFlushPendingOps: () async {},
        ),
      ),
    );
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.byKey(const Key('new_post_button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('post_composer_body_field')),
      'Pending reply',
    );
    await tester.tap(find.byKey(const Key('post_composer_done_button')));
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.byIcon(Icons.more_horiz).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('刪除').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('刪除').last);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Pending reply'), findsNothing);
    signer.result.complete(const Ed25519Signature('test-signature'));
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final reply = (await DriftPostRepository(db).list(threadId: thread.id))
        .last;
    expect(reply.isDeleted, isTrue);
    expect(find.text('Pending reply'), findsNothing);
    final ops = await DriftOpsQueueRepository(db).listAll();
    final replyOps = ops.where((op) => op.entityId == reply.id).toList();
    expect(replyOps.map((op) => op.opType).toList(), ['insert', 'delete']);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
