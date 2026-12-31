import 'dart:convert';

import 'package:ansible_node/services/v3_draft_payload_codec.dart';
import 'package:ansible_node/services/v3_drafts_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _sampleEnv = V3DraftEnvelope(
  keyId: 'dk_1',
  nonce: 'AAAAAAAAAAAAAAAA',
  ct: 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB',
);

Map<String, dynamic> _draftJson({int revision = 1}) => {
  'id': '6f1c2a9e-3b7d-4c55-9a0e-2d8f4b1c7e10',
  'kind': 'post',
  'revision': revision,
  'envelope': _sampleEnv.toJson(),
  'created_at': '2026-12-30T14:00:00Z',
  'updated_at': '2026-12-30T14:01:00Z',
  'expires_at': '2027-01-29T14:01:00Z',
};

void main() {
  test('PUT create sends base_revision=0 and expected_author_did; update sends strong If-Match', () async {
    final seen = <http.Request>[];
    final client = V3DraftsClient(
      baseUrl: 'https://relay.elix.cool',
      client: MockClient((request) async {
        seen.add(request);
        final rev = seen.length;
        return http.Response(
          jsonEncode({'draft': _draftJson(revision: rev)}),
          rev == 1 ? 201 : 200,
          headers: {'content-type': 'application/json', 'etag': '"$rev"'},
        );
      }),
    );

    final created = await client.putDraft(
      sessionToken: 'tok-1',
      draftId: '6f1c2a9e-3b7d-4c55-9a0e-2d8f4b1c7e10',
      kind: V3DraftKind.post,
      envelope: _sampleEnv,
      expectedAuthorDid: 'did:elix:zalice',
      baseRevision: 0,
    );
    expect(created.revision, 1);
    expect(created.etag, '"1"');
    final body1 = jsonDecode(seen[0].body) as Map<String, dynamic>;
    expect(body1['base_revision'], 0);
    expect(body1['expected_author_did'], 'did:elix:zalice');
    expect(seen[0].headers['if-match'], isNull);
    expect(seen[0].headers['authorization'], 'Bearer tok-1');

    final updated = await client.putDraft(
      sessionToken: 'tok-1',
      draftId: '6f1c2a9e-3b7d-4c55-9a0e-2d8f4b1c7e10',
      kind: V3DraftKind.post,
      envelope: _sampleEnv,
      expectedAuthorDid: 'did:elix:zalice',
      baseRevision: 1,
    );
    expect(updated.revision, 2);
    expect(seen[1].headers['if-match'], '"1"');
    final body2 = jsonDecode(seen[1].body) as Map<String, dynamic>;
    expect(body2.containsKey('base_revision'), isFalse);
  });

  test(
    'DELETE sends expected_author_did in JSON body (not query) with If-Match',
    () async {
      late http.Request captured;
      final client = V3DraftsClient(
        baseUrl: 'https://relay.elix.cool',
        client: MockClient((request) async {
          captured = request;
          return http.Response('', 204);
        }),
      );

      await client.deleteDraft(
        sessionToken: 'tok-1',
        draftId: '6f1c2a9e-3b7d-4c55-9a0e-2d8f4b1c7e10',
        expectedAuthorDid: 'did:elix:zalice',
        ifMatchRevision: 3,
      );
      expect(captured.method, 'DELETE');
      expect(captured.url.queryParameters, isEmpty);
      expect(captured.headers['if-match'], '"3"');
      expect(jsonDecode(captured.body), {
        'expected_author_did': 'did:elix:zalice',
      });
    },
  );

  test('maps 409 conflict, 403 invalid_origin, 403 missing_required_scope, 403 draft_sync_not_enabled, 410 published, and 429 Retry-After', () async {
    Future<V3DraftsException> captureError(
      int status,
      Map<String, dynamic> body, {
      Map<String, String> headers = const {},
    }) async {
      final client = V3DraftsClient(
        baseUrl: 'https://relay.elix.cool',
        client: MockClient(
          (_) async => http.Response(
            jsonEncode(body),
            status,
            headers: {'content-type': 'application/json', ...headers},
          ),
        ),
      );
      try {
        await client.getDraft(
          sessionToken: 'tok',
          draftId: '6f1c2a9e-3b7d-4c55-9a0e-2d8f4b1c7e10',
        );
        fail('expected V3DraftsException');
      } on V3DraftsException catch (e) {
        return e;
      }
    }

    final conflict = await captureError(
      409,
      {'error': 'draft_revision_conflict', 'draft': _draftJson(revision: 5)},
      headers: {'etag': '"5"'},
    );
    expect(conflict.isRevisionConflict, isTrue);
    expect(conflict.serverDraft?.revision, 5);
    expect(conflict.etag, '"5"');

    final origin = await captureError(403, {'error': 'invalid_origin'});
    expect(origin.isInvalidOrigin, isTrue);

    final scope = await captureError(403, {'error': 'missing_required_scope'});
    expect(scope.isMissingScope, isTrue);

    final noSync = await captureError(403, {'error': 'draft_sync_not_enabled'});
    expect(noSync.isSyncNotEnabled, isTrue);

    final pub = await captureError(410, {
      'error': 'draft_published',
      'published_entity_type': 'thread',
      'published_entity_id': 'e_123',
    });
    expect(pub.isPublished, isTrue);
    expect(pub.publishedEntityId, 'e_123');

    final rlWithHeader = await captureError(
      429,
      {'error': 'rate_limited'},
      headers: {'retry-after': '12'},
    );
    expect(rlWithHeader.isRateLimited, isTrue);
    expect(rlWithHeader.retryAfter, const Duration(seconds: 12));

    final rlWithoutHeader = await captureError(429, {'error': 'rate_limited'});
    expect(rlWithoutHeader.isRateLimited, isTrue);
    expect(rlWithoutHeader.retryAfter, isNull);
  });

  test('draft-keys and draft-sync endpoints round-trip', () async {
    final paths = <String>[];
    final client = V3DraftsClient(
      baseUrl: 'https://relay.elix.cool',
      client: MockClient((request) async {
        paths.add('${request.method} ${request.url.path}');
        if (request.url.path == '/api/v3/draft-keys') {
          return http.Response(
            jsonEncode({'generation': 2, 'key_id': 'dk_2', 'envelopes': []}),
            200,
          );
        }
        if (request.url.path == '/api/v3/draft-keys/reset') {
          return http.Response(
            jsonEncode({'generation': 3, 'key_id': 'dk_3', 'envelopes': []}),
            200,
          );
        }
        if (request.url.path == '/api/v3/draft-sync') {
          return http.Response(
            jsonEncode({'enabled': true, 'consent_version': 'v1'}),
            200,
          );
        }
        return http.Response(
          jsonEncode({'drafts': [], 'next_cursor': null}),
          200,
        );
      }),
    );

    final ks = await client.getDraftKeys(sessionToken: 'tok');
    expect(ks.generation, 2);
    expect(ks.keyId, 'dk_2');

    final reset = await client.resetDraftKeys(
      sessionToken: 'tok',
      expectedAuthorDid: 'did:elix:zalice',
      expectedGeneration: 2,
      newKeyId: 'dk_3',
      envelopes: const [],
    );
    expect(reset.generation, 3);

    final sync = await client.putDraftSync(
      sessionToken: 'tok',
      enabled: true,
      expectedAuthorDid: 'did:elix:zalice',
    );
    expect(sync.enabled, isTrue);
    expect(paths, [
      'GET /api/v3/draft-keys',
      'POST /api/v3/draft-keys/reset',
      'PUT /api/v3/draft-sync',
    ]);
  });
}
