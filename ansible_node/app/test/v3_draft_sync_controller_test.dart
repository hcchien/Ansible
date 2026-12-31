import 'dart:convert';
import 'dart:math';

import 'package:ansible_node/services/composer_draft_store.dart';
import 'package:ansible_node/services/v3_draft_payload_codec.dart';
import 'package:ansible_node/services/v3_draft_sync_controller.dart';
import 'package:ansible_node/services/v3_drafts_client.dart';
import 'package:ansible_node/services/v3_relay_client.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _alice = 'did:elix:zalice';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Future<
    ({
      V3DraftSyncController controller,
      V3LocalDraftStore localStore,
      V3DraftKeyStore keyStore,
      E2eDraftPayloadCodec codec,
      List<http.Request> requests,
    })
  >
  buildController({
    bool serverSync = true,
    required Future<http.Response> Function(http.Request) handler,
    DateTime Function()? now,
  }) async {
    final requests = <http.Request>[];
    final client = V3DraftsClient(
      baseUrl: 'https://relay.elix.cool',
      client: MockClient((req) async {
        requests.add(req);
        return handler(req);
      }),
    );
    final keyStore = V3DraftKeyStore();
    await keyStore.generateAndSave(_alice, generation: 1);
    final codec = E2eDraftPayloadCodec(keyStore: keyStore);
    final localStore = V3LocalDraftStore(backing: ComposerDraftStore());
    final controller = V3DraftSyncController(
      kind: V3DraftKind.post,
      initialPostType: 'note',
      accountDidProvider: () => _alice,
      sessionTokenProvider: () => 'tok-alice',
      serverSyncEnabledProvider: () => serverSync,
      draftsClient: client,
      localStore: localStore,
      codec: codec,
      keyStore: keyStore,
      now: now,
      random: Random(7),
      attachLifecycleListener: false,
    );
    return (
      controller: controller,
      localStore: localStore,
      keyStore: keyStore,
      codec: codec,
      requests: requests,
    );
  }

  test(
    'concurrent saves remain isolated by board, parent and account',
    () async {
      final store = V3LocalDraftStore();
      await Future.wait([
        for (final id in ['one', 'two'])
          store.write(
            V3LocalDraftRecord(
              id: id,
              kind: 'post',
              ownerDid: _alice,
              postType: 'thread',
              boardId: id,
              body: id,
              dirty: true,
            ),
          ),
        store.write(
          const V3LocalDraftRecord(
            id: 'nested',
            kind: 'reply',
            ownerDid: _alice,
            threadId: 'one',
            parentPostId: 'p',
            body: 'nested',
          ),
        ),
      ]);
      expect(await store.listForAccount(_alice), hasLength(3));
      expect(await store.listForAccount('did:other'), isEmpty);
      expect(
        (await store.findForTarget(
          _alice,
          kind: 'post',
          postType: 'thread',
          boardId: 'two',
        )).single.body,
        'two',
      );
      expect(
        await store.findForTarget(_alice, kind: 'post', postType: 'murmur'),
        isEmpty,
      );
      expect(
        await store.findForTarget(_alice, kind: 'reply', threadId: 'one'),
        isEmpty,
      );
      expect(
        (await store.findForTarget(
          _alice,
          kind: 'reply',
          threadId: 'one',
          parentPostId: 'p',
        )).single.body,
        'nested',
      );
    },
  );

  test(
    'unaccepted receipt keeps the draft and disposal flushes the last edit',
    () async {
      final env = await buildController(
        serverSync: false,
        handler: (_) async => throw StateError('unexpected request'),
      );
      final controller = env.controller;
      controller.update(body: 'first');
      await expectLater(
        controller.publish(
          entityType: 'note',
          payload: {'content': 'first'},
          submit: ({
            required entityType,
            required payload,
            required idempotencyKey,
            draftId,
            draftRevision,
          }) async => V3ContentReceipt.fromJson({'accepted': false}),
        ),
        throwsA(isA<V3RelayException>()),
      );
      expect(
        (await env.localStore.listForAccount(_alice)).single.body,
        'first',
      );
      controller.update(body: 'last');
      controller.dispose();
      expect((await env.localStore.listForAccount(_alice)).single.body, 'last');
      expect(env.requests, isEmpty);
    },
  );

  testWidgets(
    '350ms local debounce, 1.5s server debounce, 10s maxWait, and IME guard',
    (tester) async {
      var rev = 0;
      final env = await buildController(
        handler: (req) async {
          if (req.method == 'PUT') {
            rev++;
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'draft': {
                  'id': req.url.pathSegments.last,
                  'kind': body['kind'],
                  'revision': rev,
                  'envelope': body['envelope'],
                },
              }),
              rev == 1 ? 201 : 200,
              headers: {'etag': '"$rev"'},
            );
          }
          return http.Response('{}', 200);
        },
      );

      // Unknown metadata keys preserved across updates.
      env.controller.update(
        title: 'T',
        body: 'hello',
        metadataPatch: {'web_custom_tag': 'keep-me'},
      );
      expect(env.controller.state, V3DraftSyncState.editing);

      // Before 350ms: not yet persisted locally.
      await tester.pump(const Duration(milliseconds: 200));
      expect(await env.localStore.read(_alice, env.controller.draftId), isNull);

      // After 350ms: persisted locally, no server PUT yet.
      await tester.pump(const Duration(milliseconds: 200));
      final rec = await env.localStore.read(_alice, env.controller.draftId);
      expect(rec?.body, 'hello');
      expect(rec?.metadata['web_custom_tag'], 'keep-me');
      expect(env.requests, isEmpty);

      // After 1.5s total: server PUT fires.
      await tester.pump(const Duration(milliseconds: 1200));
      expect(env.requests.length, 1);
      expect(env.controller.state, V3DraftSyncState.saved);
      expect(env.controller.baseRevision, 1);

      // IME composing defers server PUT until composition ends.
      env.controller.setComposing(true);
      env.controller.update(body: 'hello world');
      await tester.pump(const Duration(seconds: 3));
      expect(env.requests.length, 1);
      env.controller.setComposing(false);
      await tester.pump(const Duration(milliseconds: 1600));
      expect(env.requests.length, 2);

      // Continuous typing every 1s hits 10s maxWait and forces a PUT.
      for (var i = 0; i < 11; i++) {
        env.controller.update(body: 'typing $i');
        await tester.pump(const Duration(seconds: 1));
      }
      expect(env.requests.length, greaterThanOrEqualTo(3));

      env.controller.dispose();
    },
  );

  testWidgets(
    'private drafts and disabled server sync never leave the device',
    (tester) async {
      final env = await buildController(
        serverSync: true,
        handler: (_) async => http.Response('{}', 200),
      );
      env.controller.update(
        title: 'Private',
        body: 'Secret',
        metadataPatch: {'visibility': 'private'},
      );
      await tester.pump(const Duration(seconds: 5));
      expect(env.requests, isEmpty);
      expect(
        (await env.localStore.read(_alice, env.controller.draftId))?.body,
        'Secret',
      );
      env.controller.dispose();

      final offEnv = await buildController(
        serverSync: false,
        handler: (_) async => http.Response('{}', 200),
      );
      offEnv.controller.update(title: 'Public', body: 'Flag off');
      await tester.pump(const Duration(seconds: 5));
      expect(offEnv.requests, isEmpty);
      expect(
        (await offEnv.localStore.read(_alice, offEnv.controller.draftId))?.body,
        'Flag off',
      );
      offEnv.controller.dispose();
    },
  );

  testWidgets(
    '403 invalid_origin -> saveFailed (no auto-retry); 403 missing_required_scope -> authRequired',
    (tester) async {
      final originEnv = await buildController(
        handler: (_) async =>
            http.Response(jsonEncode({'error': 'invalid_origin'}), 403),
      );
      originEnv.controller.update(title: 'T', body: 'B');
      await tester.pump(const Duration(seconds: 2));
      expect(originEnv.controller.state, V3DraftSyncState.saveFailed);
      expect(originEnv.controller.errorCode, 'invalid_origin');
      final countAfterFirst = originEnv.requests.length;
      await tester.pump(const Duration(seconds: 30));
      expect(originEnv.requests.length, countAfterFirst); // no auto-retry
      expect(
        (await originEnv.localStore.read(
          _alice,
          originEnv.controller.draftId,
        ))?.body,
        'B',
      );
      originEnv.controller.dispose();

      final scopeEnv = await buildController(
        handler: (_) async =>
            http.Response(jsonEncode({'error': 'missing_required_scope'}), 403),
      );
      scopeEnv.controller.update(title: 'T', body: 'B');
      await tester.pump(const Duration(seconds: 2));
      expect(scopeEnv.controller.state, V3DraftSyncState.authRequired);
      expect(scopeEnv.controller.errorCode, 'missing_required_scope');
      scopeEnv.controller.dispose();
    },
  );

  testWidgets(
    '429 honors Retry-After when present and backs off + stops after 5 failures when absent',
    (tester) async {
      final env = await buildController(
        handler: (_) async =>
            http.Response(jsonEncode({'error': 'rate_limited'}), 429),
      );
      // Verify backoff schedule bounds (2, 4, 8, 16, 32, capped at 60 +- 20% jitter).
      final d1 = env.controller.computeBackoffDelay(1);
      expect(d1.inMilliseconds, inInclusiveRange(1600, 2400));
      final d6 = env.controller.computeBackoffDelay(6);
      expect(d6.inMilliseconds, inInclusiveRange(48000, 72000));
      expect(
        env.controller.computeBackoffDelay(
          1,
          retryAfter: const Duration(seconds: 17),
        ),
        const Duration(seconds: 17),
      );

      env.controller.update(title: 'T', body: 'Rate limited');
      // Pump long enough for all 5 consecutive failures to exhaust auto-retry.
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 120));
      expect(env.requests.length, 5);
      expect(env.controller.state, V3DraftSyncState.saveFailed);
      // Frozen envelope snapshot reused across retries (identical nonce & ct).
      final firstBody =
          jsonDecode(env.requests.first.body) as Map<String, dynamic>;
      final lastBody =
          jsonDecode(env.requests.last.body) as Map<String, dynamic>;
      expect(lastBody['envelope']['nonce'], firstBody['envelope']['nonce']);
      expect(lastBody['envelope']['ct'], firstBody['envelope']['ct']);

      // No further auto-retries after 5 failures.
      await tester.pump(const Duration(seconds: 120));
      expect(env.requests.length, 5);
      env.controller.dispose();
    },
  );

  testWidgets(
    '409 conflict default Keep Both creates new UUID and preserves server draft',
    (tester) async {
      final serverPlain = const V3DraftPlaintext(
        postType: 'note',
        title: 'Server title',
        body: 'Server body',
      );
      late E2eDraftPayloadCodec codecRef;
      var conflictTriggered = false;
      final env = await buildController(
        handler: (req) async {
          final draftId = req.url.pathSegments.last;
          if (!conflictTriggered) {
            conflictTriggered = true;
            final srvEnv = await codecRef.encode(
              accountDid: _alice,
              draftId: draftId,
              kind: V3DraftKind.post,
              plaintext: serverPlain,
            );
            return http.Response(
              jsonEncode({
                'error': 'draft_revision_conflict',
                'draft': {
                  'id': draftId,
                  'kind': 'post',
                  'revision': 4,
                  'envelope': srvEnv.toJson(),
                },
              }),
              409,
              headers: {'etag': '"4"'},
            );
          }
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'draft': {
                'id': draftId,
                'kind': 'post',
                'revision': 1,
                'envelope': body['envelope'],
              },
            }),
            201,
            headers: {'etag': '"1"'},
          );
        },
      );
      codecRef = env.codec;

      final originalId = env.controller.draftId;
      env.controller.update(title: 'Local', body: 'Local edit');
      await tester.pump(const Duration(seconds: 2));
      expect(env.controller.state, V3DraftSyncState.conflict);
      expect(env.controller.conflictServerPlaintext?.body, 'Server body');

      await env.controller.resolveConflictKeepBoth();
      expect(env.controller.draftId, isNot(originalId));
      expect(env.controller.baseRevision, 1);
      expect(env.controller.state, V3DraftSyncState.saved);
      env.controller.dispose();
    },
  );

  testWidgets(
    'idempotency key reused across publishUnknown retries; never rotated on 422 reused',
    (tester) async {
      final env = await buildController(
        serverSync: false,
        handler: (_) async => http.Response('{}', 200),
      );
      env.controller.update(title: 'Post', body: 'Body');

      final seenKeys = <String>[];
      var attempts = 0;

      // First publish hits 503 all 3 times -> publishUnknown.
      final pubFuture = env.controller.publish(
        entityType: 'note',
        payload: {'title': 'Post', 'content': 'Body'},
        submit:
            ({
              required entityType,
              required payload,
              required idempotencyKey,
              draftId,
              draftRevision,
            }) async {
              seenKeys.add(idempotencyKey);
              attempts++;
              throw const V3RelayException(
                statusCode: 503,
                error: 'unavailable',
              );
            },
      );
      await tester.pump(const Duration(seconds: 10));
      await tester.pump(const Duration(seconds: 10));
      final res1 = await pubFuture;
      expect(res1, isNull);
      expect(env.controller.state, V3DraftSyncState.publishUnknown);
      expect(env.controller.isLockedForPublish, isTrue);
      expect(attempts, 3);
      expect(seenKeys.toSet().length, 1);
      final originalKey = seenKeys.first;

      // Manual retry reuses the EXACT same Idempotency-Key and succeeds.
      final res2 = await env.controller.publish(
        entityType: 'note',
        payload: {'title': 'Post', 'content': 'Body'},
        submit:
            ({
              required entityType,
              required payload,
              required idempotencyKey,
              draftId,
              draftRevision,
            }) async {
              seenKeys.add(idempotencyKey);
              return const V3ContentReceipt(
                accepted: true,
                publicationId: 'pub_1',
                sequence: 1,
                authorDid: _alice,
                entityType: 'note',
                entityId: 'e_1',
                custodyClass: 'hosted_custody',
              );
            },
      );
      expect(res2?.accepted, isTrue);
      expect(seenKeys.last, originalKey);
      expect(env.controller.state, V3DraftSyncState.published);

      // 422 idempotency_key_reused NEVER auto-rotates the key.
      env.controller.update(title: 'Post 2', body: 'Body 2');
      String? reusedKey;
      await expectLater(
        () => env.controller.publish(
          entityType: 'note',
          payload: {'title': 'Post 2', 'content': 'Body 2'},
          submit:
              ({
                required entityType,
                required payload,
                required idempotencyKey,
                draftId,
                draftRevision,
              }) async {
                reusedKey = idempotencyKey;
                throw const V3RelayException(
                  statusCode: 422,
                  error: 'idempotency_key_reused',
                );
              },
        ),
        throwsA(isA<V3RelayException>()),
      );
      expect(env.controller.state, V3DraftSyncState.publishFailed);
      expect(env.controller.idempotencyKey, reusedKey);
      env.controller.dispose();
    },
  );

  testWidgets(
    'locked state when server has key_id missing locally, and resetDraftKey switches generation',
    (tester) async {
      final requests = <http.Request>[];
      final client = V3DraftsClient(
        baseUrl: 'https://relay.elix.cool',
        client: MockClient((req) async {
          requests.add(req);
          if (req.url.path == '/api/v3/draft-keys') {
            return http.Response(
              jsonEncode({
                'generation': 2,
                'key_id': 'dk_other',
                'envelopes': [],
              }),
              200,
            );
          }
          if (req.url.path == '/api/v3/draft-keys/reset') {
            return http.Response(
              jsonEncode({
                'generation': 3,
                'key_id': jsonDecode(req.body)['key_id'],
                'envelopes': [],
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'drafts': []}), 200);
        }),
      );
      final keyStore = V3DraftKeyStore(); // empty -> no DK on this device
      final codec = E2eDraftPayloadCodec(keyStore: keyStore);
      final localStore = V3LocalDraftStore(backing: ComposerDraftStore());
      final controller = V3DraftSyncController(
        kind: V3DraftKind.post,
        initialPostType: 'note',
        accountDidProvider: () => _alice,
        sessionTokenProvider: () => 'tok',
        serverSyncEnabledProvider: () => true,
        draftsClient: client,
        localStore: localStore,
        codec: codec,
        keyStore: keyStore,
        attachLifecycleListener: false,
      );

      await controller.restore();
      expect(controller.state, V3DraftSyncState.locked);

      await controller.resetDraftKey(expectedGeneration: 2);
      expect(
        requests.any((r) => r.url.path == '/api/v3/draft-keys/reset'),
        isTrue,
      );
      expect(await keyStore.load(_alice), isNotNull);
      controller.dispose();
    },
  );
}
