import 'dart:convert';

import 'package:ansible_domain/ansible_domain.dart';
import 'package:ansible_node/screens/v3_discard_draft.dart';
import 'package:ansible_node/screens/v3_public_composer.dart';
import 'package:ansible_node/screens/v3_reply_composer.dart';
import 'package:ansible_node/services/composer_draft_store.dart';
import 'package:ansible_node/services/terms_acceptance_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'v3_native_lifecycle_test.dart' as fixture;

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({
      TermsAcceptanceStore.preferenceKey: TermsAcceptanceStore.currentVersion,
    });
  });

  testWidgets(
    'public composer saves locally, restores on reopen, and sends Idempotency-Key on publish',
    (tester) async {
      final h = fixture.Harness();
      h.tier = 2;
      await h.login();

      // Open composer, type text, close with "Keep draft & close".
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => Scaffold(
                      body: V3PublicComposer(
                        service: h.service,
                        boards: const [],
                        initialType: 'murmur',
                      ),
                    ),
                  ),
                ),
                child: const Text('Compose'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Compose'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('v3_compose_content')),
        '保留這段草稿內容',
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const Key('v3_draft_status_strip')), findsOneWidget);

      await tester.tap(find.byKey(const Key('v3_compose_close')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('v3_keep_draft_close')));
      await tester.pumpAndSettle();

      // Reopen composer -> draft is restored automatically without publishing.
      await tester.tap(find.text('Compose'));
      await tester.pumpAndSettle();
      expect(find.text('保留這段草稿內容'), findsOneWidget);
      expect(h.requests.where((r) => r.url.path == '/api/v3/content'), isEmpty);

      // Review & Confirm publish -> sends Idempotency-Key header.
      await tester.tap(find.byKey(const Key('v3_compose_submit')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('v3_compose_submit')));
      await tester.pumpAndSettle();

      final posts = h.requests
          .where((r) => r.url.path == '/api/v3/content' && r.method == 'POST')
          .toList();
      expect(posts.length, 1);
      expect(posts.first.headers['idempotency-key'], isNotNull);
      expect(posts.first.headers['idempotency-key']!.length, greaterThan(10));

      final sent = jsonDecode(posts.first.body);
      expect(sent['entity_id'], 'e_${posts.first.headers["idempotency-key"]}');
      expect(sent['expected_author_did'], fixture.alice);
      // After publish, local draft is cleared.
      expect(
        await h.service.localDraftStore.listForAccount(fixture.alice),
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox());
      h.dispose();
    },
  );

  testWidgets(
    'reply composer restores draft for thread and clears on discard',
    (tester) async {
      final h = fixture.Harness();
      h.tier = 2;
      await h.login();
      const target = AppViewTimelineItem(
        entityType: 'thread',
        entityId: 'thread-42',
        authorDid: fixture.alice,
        payload: {'content': 'Root'},
      );

      await h.service.localDraftStore.write(
        const V3LocalDraftRecord(
          id: '11111111-2222-4333-8444-555555555555',
          ownerDid: fixture.alice,
          kind: 'reply',
          threadId: 'thread-42',
          body: '已還原的回覆草稿',
          dirty: true,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) =>
                      V3ReplyComposer(service: h.service, target: target),
                ),
                child: const Text('Reply'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Reply'));
      await tester.pumpAndSettle();
      expect(find.text('已還原的回覆草稿'), findsOneWidget);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('v3_discard_draft')));
      await tester.pumpAndSettle();
      expect(
        await h.service.localDraftStore.listForAccount(fixture.alice),
        isEmpty,
      );

      await tester.pumpWidget(const SizedBox());
      h.dispose();
    },
  );

  testWidgets(
    'logout keeps encrypted draft + DK when user selects keepEncrypted, clears on discard',
    (tester) async {
      final h = fixture.Harness();
      await h.login();
      await h.service.draftKeyStore.generateAndSave(fixture.alice);
      await h.service.localDraftStore.write(
        const V3LocalDraftRecord(
          id: '22222222-2222-4333-8444-555555555555',
          ownerDid: fixture.alice,
          kind: 'post',
          postType: 'murmur',
          body: '未同步草稿',
          dirty: true,
        ),
      );

      expect(await h.service.hasUnsyncedLocalDrafts(), isTrue);
      await h.service.logout(keepEncryptedDrafts: true);
      expect(await h.service.draftKeyStore.load(fixture.alice), isNotNull);
      expect(
        (await h.service.localDraftStore.listForAccount(fixture.alice)).length,
        1,
      );

      await h.login();
      await h.service.logout(keepEncryptedDrafts: false);
      expect(await h.service.draftKeyStore.load(fixture.alice), isNull);
      expect(
        await h.service.localDraftStore.listForAccount(fixture.alice),
        isEmpty,
      );

      // Also verify conflict & logout dialogs render with expected default buttons.
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Column(
              children: [
                TextButton(
                  onPressed: () => showV3DraftConflictDialog(
                    context,
                    localPreview: 'L',
                    serverPreview: 'S',
                  ),
                  child: const Text('Conflict'),
                ),
                TextButton(
                  onPressed: () => showV3LogoutDraftsDialog(context),
                  child: const Text('LogoutDlg'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.text('Conflict'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('v3_draft_conflict_keep_both')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('v3_draft_conflict_keep_both')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('LogoutDlg'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('v3_logout_draft_keep')), findsOneWidget);
      await tester.tap(find.byKey(const Key('v3_logout_draft_cancel')));
      await tester.pumpAndSettle();

      h.dispose();
    },
  );
}
