import 'dart:convert';

import 'package:ansible_did/ansible_did.dart';
import 'package:ansible_node/services/op_signature_payload.dart';
import 'package:ansible_node/services/ops_dispatch_service.dart';
import 'package:ansible_node/services/relay_ops_client.dart';
import 'package:ansible_store/ansible_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('signAndEnqueue signs using opId plus payload', () async {
    final repo = InMemoryOpsQueueRepository();
    final service = OpsDispatchService(
      repository: repo,
      signer: _RecordingSigner(),
      relayClient: RelayOpsClient(
        client: MockClient((_) async => http.Response('{}', 500)),
      ),
    );

    final entry = CrdtOpBuilder.createPost(
      authorDid: 'did:key:z6MkTest',
      entityId: 'post-1',
      boardId: 'board-1',
      threadId: 'thread-1',
      content: 'hello',
    );

    final signed = await service.signAndEnqueue(entry);
    final queued = await repo.listPending();
    final payload = jsonDecode(
      utf8.decode(base64Decode(entry.payload)),
    ) as Map<String, dynamic>;

    expect(
      signed.signature,
      'signed:${OpSignaturePayload.fromQueueEntry(entry)}',
    );
    expect(queued.single.signature, signed.signature);
    expect(payload['boardId'], 'board-1');
    expect(payload['threadId'], 'thread-1');
    expect(payload['content'], 'hello');
  });

  test('sign fails closed when the production signer is unavailable', () async {
    final service = OpsDispatchService(
      repository: InMemoryOpsQueueRepository(),
      signer: _FailingSigner(),
      relayClient: RelayOpsClient(
        client: MockClient((_) async => http.Response('{}', 500)),
      ),
    );

    expect(
      () => service.sign(_entry()),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('insecure signing fallback is disabled'),
        ),
      ),
    );
  });

  test('flushPending marks accepted ops as synced', () async {
    final repo = InMemoryOpsQueueRepository();
    await repo.enqueue(_entry());

    final service = OpsDispatchService(
      repository: repo,
      signer: _RecordingSigner(),
      relayClient: RelayOpsClient(
        client: MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['op_id'], 'op-1');
          expect(body['author_did'], 'did:key:z6MkTest');
          return http.Response(
            jsonEncode({'accepted': true, 'log_id': 1}),
            202,
          );
        }),
      ),
    );

    await service.flushPending();

    expect(await repo.countPending(), 0);
    expect((await repo.listAll()).single.status, 'synced');
  });

  test('flushPending marks malformed ops as rejected', () async {
    final repo = InMemoryOpsQueueRepository();
    await repo.enqueue(_entry());

    final service = OpsDispatchService(
      repository: repo,
      signer: _RecordingSigner(),
      relayClient: RelayOpsClient(
        client: MockClient((_) async {
          return http.Response(jsonEncode({'error': 'invalid_value'}), 422);
        }),
      ),
    );

    final summary = await service.flushPending();

    expect(await repo.countPending(), 0);
    expect((await repo.listAll()).single.status, 'rejected');
    expect(summary.rejectionReasons, [
      'op-1: RelayOpsException(422 invalid_value)',
    ]);
  });

  test(
    'recovery key signatures remain retryable until relay accepts them',
    () async {
      final repo = InMemoryOpsQueueRepository();
      await repo.enqueue(_entry());
      var active = false;
      final service = OpsDispatchService(
        repository: repo,
        pendingRecoveryCheck: (_) async => true,
        relayClient: RelayOpsClient(
          client: MockClient(
            (_) async => active
                ? http.Response('{"accepted":true,"log_id":1}', 202)
                : http.Response('{"error":"invalid_signature"}', 401),
          ),
        ),
      );
      final waiting = await service.flushPending();
      expect(waiting.retryReason, 'identity_recovery_pending');
      expect((await repo.listAll()).single.status, 'blocked');
      await repo.retryBlocked();
      active = true;
      expect((await service.flushPending()).sent, 1);
      expect((await repo.listAll()).single.status, 'synced');
    },
  );

  test('unrelated invalid signatures remain rejected', () async {
    final repo = InMemoryOpsQueueRepository();
    await repo.enqueue(_entry());
    final service = OpsDispatchService(
      repository: repo,
      pendingRecoveryCheck: (_) async => false,
      relayClient: RelayOpsClient(
        client: MockClient(
          (_) async => http.Response('{"error":"invalid_signature"}', 401),
        ),
      ),
    );
    await service.flushPending();
    expect((await repo.listAll()).single.status, 'rejected');
  });

  test(
    'flushPending retries server errors at the next manual boundary',
    () async {
      final repo = InMemoryOpsQueueRepository();
      await repo.enqueue(_entry());
      var calls = 0;
      final service = OpsDispatchService(
        repository: repo,
        signer: _RecordingSigner(),
        relayClient: RelayOpsClient(
          client: MockClient((_) async {
            calls += 1;
            if (calls == 1) {
              return http.Response('{"error":"server_error"}', 500);
            }
            return http.Response('{"accepted":true,"log_id":1}', 202);
          }),
        ),
      );

      final failed = await service.flushPending();
      expect(failed.retryPending, 1);
      expect(
        failed.retryReason,
        contains('RelayOpsException(500 server_error)'),
      );
      expect((await repo.listAll()).single.status, 'blocked');

      expect(await repo.retryBlocked(), 1);
      final retried = await service.flushPending();
      expect(retried.sent, 1);
      expect((await repo.listAll()).single.status, 'synced');
    },
  );

  test('flushPending retains policy-blocked ops for a later retry', () async {
    final repo = InMemoryOpsQueueRepository();
    await repo.enqueue(_entry());

    final service = OpsDispatchService(
      repository: repo,
      signer: _RecordingSigner(),
      relayClient: RelayOpsClient(
        client: MockClient((_) async {
          return http.Response(
            jsonEncode({'error': 'posting_policy_unsatisfied'}),
            403,
          );
        }),
      ),
    );

    await service.flushPending();

    expect(await repo.countPending(), 0);
    expect((await repo.listAll()).single.status, 'blocked');

    expect(await repo.retryBlocked(), 1);
    expect(await repo.countPending(), 1);
    expect((await repo.listAll()).single.status, 'pending');
  });

  test(
    'flushPending preserves unverified DID ops for explicit authorization retry',
    () async {
      final repo = InMemoryOpsQueueRepository();
      await repo.enqueue(_entry());

      final service = OpsDispatchService(
        repository: repo,
        signer: _RecordingSigner(),
        relayClient: RelayOpsClient(
          client: MockClient((_) async {
            return http.Response(jsonEncode({'error': 'unverified_did'}), 401);
          }),
        ),
      );

      await service.flushPending();

      expect(await repo.countPending(), 0);
      expect((await repo.listAll()).single.status, 'blocked');
      expect((await repo.listAll()).single.sentAt, isNotNull);
    },
  );
}

OpsQueueEntry _entry() {
  return OpsQueueEntry(
    opId: 'op-1',
    authorDid: 'did:key:z6MkTest',
    entityType: 'post',
    entityId: 'post-1',
    opType: 'insert',
    payload: 'aGVsbG8=',
    signature: 'sig',
    createdAt: DateTime(2026, 5, 2),
  );
}

class _RecordingSigner implements DidSigner {
  @override
  Future<Ed25519Signature> sign(List<int> message) async {
    return Ed25519Signature('signed:${utf8.decode(message)}');
  }
}

class _FailingSigner implements DidSigner {
  @override
  Future<Ed25519Signature> sign(List<int> message) async {
    throw StateError('key unavailable');
  }
}
