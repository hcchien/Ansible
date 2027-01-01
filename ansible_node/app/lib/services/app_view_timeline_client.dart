import 'dart:convert';

import 'package:ansible_domain/ansible_domain.dart';
import 'package:http/http.dart' as http;

import '../config/protocol.dart';

import 'content_signature_source.dart';

/// Compatibility DTO client for the selected Relay public query API. Native
/// V3 callers supply only the Core origin and read current server content.
/// Legacy clients may still use this DTO against the legacy read service.
/// Signature status is reported by the server, not independently verified here.
class AppViewTimelineClient {
  final String baseUrl;
  final http.Client _client;

  AppViewTimelineClient({required this.baseUrl, http.Client? client})
    : _client = client ?? http.Client();

  void close() => _client.close();

  /// Fetches a board's curated external (fediverse) items from the committed
  /// AppView contract:
  /// `GET /api/v1/boards/:board_id/external?cursor=&limit=`.
  ///
  /// These items are NEVER verified Elix content (`sig_verified == false`,
  /// `reputation_tier == external_unverified`). The caller must already have
  /// confirmed BOTH gates (board.externalInclusion AND the user opt-in) before
  /// calling — this client does no gating itself (inbound-federation D4).
  Future<AppViewExternalPage> fetchBoardExternal(
    String boardId, {
    String? cursor,
    int limit = 50,
  }) async {
    final base = baseUrl.replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse('$base/api/v1/boards/$boardId/external').replace(
      queryParameters: {
        if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
        'limit': '$limit',
      },
    );
    final response = await _client.get(uri, headers: AnsibleProtocol.headers);

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('AppView board external failed: ${response.statusCode}');
    }

    // Decode as UTF-8 explicitly: external content is real fediverse text
    // (often CJK), and http defaults `.body` to Latin-1 absent a charset.
    final body =
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    final items = (body['items'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map((raw) {
          final m = Map<String, dynamic>.from(raw);
          return AppViewExternalItem(
            logId: m['log_id'],
            opId: m['op_id'] as String? ?? '',
            boardId: m['board_id'] as String? ?? boardId,
            content: m['content'] as String? ?? '',
            createdAt: m['created_at'] is String
                ? DateTime.tryParse(m['created_at'] as String)
                : null,
            externalActorUri: m['external_actor_uri'] as String? ?? '',
            externalInstance: m['external_instance'] as String? ?? '',
            complianceLevel: m['compliance_level'] as String? ?? 'unknown',
            reputationTier:
                m['reputation_tier'] as String? ?? 'external_unverified',
            origin: m['origin'] as String? ?? 'activitypub',
          );
        })
        .toList();

    return AppViewExternalPage(
      items: items,
      nextCursor: body['next_cursor'] as String?,
      hasMore: body['has_more'] as bool? ?? false,
    );
  }

  Future<AppViewTimelinePage> fetch({
    required List<String> dids,
    int? cursor,
    String? viewerDid,
    bool includeEngagement = true,
    int limit = 50,
  }) async {
    final uri = Uri.parse(
      '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/api/v1/timeline',
    );
    final response = await _client.post(
      uri,
      headers: const {
        'content-type': 'application/json',
        ...AnsibleProtocol.headers,
      },
      body: jsonEncode({
        'dids': dids,
        if (viewerDid != null) 'viewer': viewerDid,
        if (cursor != null) 'cursor': cursor,
        if (!includeEngagement) 'include_engagement': false,
        'limit': limit,
      }),
    );

    return _parse('timeline', response);
  }

  /// Fetches the reader's home feed from the configured server.
  /// V3 Core queries current content directly; no client projection is needed.
  Future<AppViewTimelinePage> fetchHome({
    required String readerDid,
    String? sessionToken,
    int? cursor,
    bool includeEngagement = true,
    int limit = 50,
    String sort = 'chronological',
    int minTrustTier = 0,
  }) async {
    final base = baseUrl.replaceAll(RegExp(r'/+$'), '');
    final uri =
        Uri.parse('$base/api/${sessionToken == null ? 'v1' : 'v3'}/home')
            .replace(
              queryParameters: {
                'reader': readerDid,
                if (cursor != null) 'cursor': '$cursor',
                if (!includeEngagement) 'include_engagement': 'false',
                'limit': '$limit',
                if (sort != 'chronological') 'sort': sort,
                if (minTrustTier > 0) 'min_trust_tier': '$minTrustTier',
              },
            );
    final response = await _client.get(
      uri,
      headers: {
        ...AnsibleProtocol.headers,
        if (sessionToken != null) 'authorization': 'Bearer $sessionToken',
      },
    );
    return _parse('home', response);
  }

  /// Guest Home requests board discussions only. Discover retains all public roots. The
  /// AppView applies the same signature, visibility, and deletion gates as its
  /// other timeline endpoints.
  Future<AppViewTimelinePage> fetchExplore({
    bool guestHome = false,
    int? cursor,
    String? viewerDid,
    bool includeEngagement = true,
    int limit = 50,
    String sort = 'chronological',
    int minTrustTier = 0,
  }) async {
    final base = baseUrl.replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse('$base/api/v1/explore').replace(
      queryParameters: {
        if (guestHome) 'scope': 'boards',
        if (viewerDid != null) 'viewer': viewerDid,
        if (cursor != null) 'cursor': '$cursor',
        if (!includeEngagement) 'include_engagement': 'false',
        'limit': '$limit',
        if (sort != 'chronological') 'sort': sort,
        if (minTrustTier > 0) 'min_trust_tier': '$minTrustTier',
      },
    );
    final response = await _client.get(uri, headers: AnsibleProtocol.headers);
    return _parse('explore', response);
  }

  /// Fetches comments threaded under [threadId] (a content/thread entity id) via
  /// `GET /api/v1/thread/:thread_id`. Used by the content-detail screen to show
  /// replies on a standalone murmur/note.
  Future<AppViewTimelinePage> fetchThread({
    required String threadId,
    int? cursor,
    String? viewerDid,
    bool includeEngagement = true,
    int limit = 100,
    int minTrustTier = 0,
  }) async {
    final base = baseUrl.replaceAll(RegExp(r'/+$'), '');
    final uri =
        Uri.parse('$base/api/v1/thread/${Uri.encodeComponent(threadId)}')
            .replace(
              queryParameters: {
                if (viewerDid != null) 'viewer': viewerDid,
                if (cursor != null) 'cursor': '$cursor',
                if (!includeEngagement) 'include_engagement': 'false',
                if (!includeEngagement) 'content_only': 'true',
                'limit': '$limit',
                if (minTrustTier > 0) 'min_trust_tier': '$minTrustTier',
              },
            );
    final response = await _client.get(uri, headers: AnsibleProtocol.headers);
    return _parse('thread', response);
  }

  Future<AppViewTimelinePage> fetchBoardFeed({
    required String boardId,
    int? cursor,
    String? viewerDid,
    bool includeEngagement = true,
    int limit = 50,
    String sort = 'chronological',
    int minTrustTier = 0,
  }) async {
    final base = baseUrl.replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse('$base/api/v1/board-feed').replace(
      queryParameters: {
        if (viewerDid != null) 'viewer': viewerDid,
        'board_id': boardId,
        if (cursor != null) 'cursor': '$cursor',
        if (!includeEngagement) 'include_engagement': 'false',
        if (!includeEngagement) 'content_only': 'true',
        if (!includeEngagement) 'roots_only': 'true',
        'limit': '$limit',
        'sort': sort,
        'min_trust_tier': '$minTrustTier',
      },
    );
    return _parse(
      'board-feed',
      await _client.get(uri, headers: AnsibleProtocol.headers),
    );
  }

  Future<AppViewTimelinePage> search({
    required String query,
    String? viewerDid,
    bool includeEngagement = true,
    int limit = 20,
  }) async {
    final base = baseUrl.replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse('$base/api/v1/search').replace(
      queryParameters: {
        if (viewerDid != null) 'viewer': viewerDid,
        'q': query,
        if (!includeEngagement) 'include_engagement': 'false',
        'limit': '$limit',
      },
    );
    return _parse(
      'search',
      await _client.get(uri, headers: AnsibleProtocol.headers),
    );
  }

  /// Attribution must include all reaction pages, not just the first replies.
  Future<AppViewTimelinePage> fetchCompleteThread({
    required String threadId,
  }) async {
    final items = <AppViewTimelineItem>[];
    int? cursor;
    do {
      final page = await fetchThread(threadId: threadId, cursor: cursor);
      items.addAll(page.items);
      if (!page.hasMore ||
          page.nextCursor == null ||
          page.nextCursor == cursor) {
        break;
      }
      cursor = page.nextCursor;
    } while (true);
    return AppViewTimelinePage(items: items);
  }

  Future<CommunityNotesBundle> fetchCommunityNotes({
    required String targetRef,
    int limit = 20,
  }) async {
    final base = baseUrl.replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse('$base/api/v1/context-notes')
        .replace(queryParameters: {'target_ref': targetRef, 'limit': '$limit'});
    final response = await _client.get(uri, headers: AnsibleProtocol.headers);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('AppView context notes failed: ${response.statusCode}');
    }

    final body =
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    final targetRaw = body['target'];
    final target = targetRaw is Map
        ? CommunityNoteTarget.fromJson(Map<String, dynamic>.from(targetRaw))
        : null;
    final notes = (body['notes'] as List? ?? const [])
        .whereType<Map>()
        .map((raw) => CommunityNote.fromJson(Map<String, dynamic>.from(raw)))
        .toList(growable: false);
    return CommunityNotesBundle(target: target, notes: notes);
  }

  Future<List<AppViewTimelineItem>> fetchEngagement(
    List<AppViewTimelineItem> items, {
    String? viewerDid,
  }) async {
    if (items.isEmpty) return items;
    final stats = <String, Map<String, dynamic>>{};
    final targets = {
      for (final i in items.where(
        (i) => const [
          'thread',
          'post',
          'comment',
          'murmur',
          'note',
        ].contains(i.entityType),
      ))
        '${i.entityType}:${i.entityId}': {
          'entity_type': i.entityType,
          'entity_id': i.entityId,
        },
    }.values.toList();
    for (var offset = 0; offset < targets.length; offset += 100) {
      final response = await _client
          .post(
            Uri.parse(
              '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/api/v1/engagement',
            ),
            headers: const {
              'content-type': 'application/json',
              ...AnsibleProtocol.headers,
            },
            body: jsonEncode({
              'targets': targets.skip(offset).take(100).toList(),
              if (viewerDid != null) 'viewer': viewerDid,
            }),
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        throw StateError('Engagement unavailable');
      }
      final body =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      for (final row in (body['items'] as List? ?? const []).whereType<Map>()) {
        final stat = Map<String, dynamic>.from(row);
        stats['${stat['entity_type']}:${stat['entity_id']}'] = stat;
      }
    }
    return items.map((item) {
      final stat = stats['${item.entityType}:${item.entityId}'];
      return stat == null ? item : item.withEngagement(stat);
    }).toList();
  }

  AppViewTimelinePage _parse(String label, http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('AppView $label failed: ${response.statusCode}');
    }

    final body =
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    final items =
        ((label == 'search' ? body['posts'] ?? body['items'] : body['items'])
                    as List<dynamic>? ??
                const [])
            .whereType<Map>()
            .map((raw) {
              final m = Map<String, dynamic>.from(raw);
              ServerContentSignatures.record(m);
              return AppViewTimelineItem(
                publicationId: m['publication_id'] as String?,
                sequence: (m['sequence'] as num?)?.toInt(),
                revision: (m['revision'] as num?)?.toInt(),
                signature: m['signature'] as String?,
                signatureFormat: m['signature_format'] as String?,
                publicKeyHex: m['public_key_hex'] as String?,
                keyVersion: (m['key_version'] as num?)?.toInt(),
                signedDocument: m['signed_document'] is Map
                    ? Map<String, dynamic>.from(m['signed_document'] as Map)
                    : null,
                signatureVerified: m['sig_verified'] == true,
                isExternal: isExternalServerRow(m),
                entityType: m['entity_type'] as String? ?? '',
                entityId: m['entity_id'] as String? ?? '',
                authorDid: m['author_did'] as String? ?? '',
                canonicalAuthorDid: m['canonical_author_did'] as String?,
                authorDisplayName:
                    m['author_display_name'] as String? ??
                    m['authorDisplayName'] as String?,
                authorHandle:
                    m['author_handle'] as String? ??
                    m['authorHandle'] as String?,
                authorReputationTier:
                    m['reputation_tier'] as String? ??
                    m['author_reputation_tier'] as String?,
                boardId: m['board_id'] as String?,
                threadId: m['thread_id'] as String?,
                visibility: m['visibility'] as String?,
                createdAt: m['created_at'] is String
                    ? DateTime.tryParse(m['created_at'] as String)
                    : null,
                engagementLoaded: m['engagement_loaded'] != false,
                myReaction: m['my_reaction'] is Map
                    ? Map<String, dynamic>.from(m['my_reaction'] as Map)
                    : null,
                reactionCount: (m['reaction_count'] as num?)?.toInt() ?? 0,
                commentCount: (m['comment_count'] as num?)?.toInt() ?? 0,
                payload: Map<String, dynamic>.from(
                  (m['payload'] as Map?) ?? const {},
                ),
              );
            })
            .toList();

    return AppViewTimelinePage(
      items: items,
      nextCursor: body['next_cursor'] as int?,
      hasMore: body['has_more'] as bool? ?? false,
    );
  }
}

class CommunityNotesBundle {
  const CommunityNotesBundle({required this.target, required this.notes});
  final CommunityNoteTarget? target;
  final List<CommunityNote> notes;
}

class CommunityNoteTarget {
  const CommunityNoteTarget({
    required this.entityType,
    required this.entityId,
    required this.opId,
    required this.contentHash,
  });

  final String entityType;
  final String entityId;
  final String opId;
  final String contentHash;

  factory CommunityNoteTarget.fromJson(Map<String, dynamic> json) =>
      CommunityNoteTarget(
        entityType: json['entity_type'] as String? ?? '',
        entityId: json['entity_id'] as String? ?? '',
        opId: json['op_id'] as String? ?? '',
        contentHash: json['content_hash'] as String? ?? '',
      );
}

class CommunityNote {
  const CommunityNote({
    required this.noteId,
    required this.authorDid,
    required this.body,
    required this.sources,
    required this.target,
  });

  final String noteId;
  final String authorDid;
  final String body;
  final List<CommunityNoteSource> sources;
  final CommunityNoteTarget target;

  factory CommunityNote.fromJson(Map<String, dynamic> json) => CommunityNote(
    noteId: json['note_id'] as String? ?? '',
    authorDid: json['author_did'] as String? ?? '',
    body: json['body'] as String? ?? '',
    sources: (json['sources'] as List? ?? const [])
        .whereType<Map>()
        .map(
          (raw) => CommunityNoteSource.fromJson(Map<String, dynamic>.from(raw)),
        )
        .toList(growable: false),
    target: CommunityNoteTarget(
      entityType: json['target_entity_type'] as String? ?? '',
      entityId: json['target_entity_id'] as String? ?? '',
      opId: json['target_op_id'] as String? ?? '',
      contentHash: json['target_content_hash'] as String? ?? '',
    ),
  );
}

class CommunityNoteSource {
  const CommunityNoteSource({required this.url, this.title});
  final String url;
  final String? title;

  factory CommunityNoteSource.fromJson(Map<String, dynamic> json) =>
      CommunityNoteSource(
        url: json['url'] as String? ?? '',
        title: json['title'] as String?,
      );
}

/// A single curated external (fediverse) item surfaced into a board. It is
/// honestly-labeled external content — never verified Elix content, never a
/// 真人 author (inbound-federation Constitution Review §5).
class AppViewExternalItem {
  const AppViewExternalItem({
    required this.opId,
    required this.boardId,
    required this.content,
    required this.externalActorUri,
    required this.externalInstance,
    required this.complianceLevel,
    this.logId,
    this.createdAt,
    this.reputationTier = 'external_unverified',
    this.origin = 'activitypub',
  });

  /// AppView log id (int in the contract, kept dynamic for robustness).
  final Object? logId;
  final String opId;
  final String boardId;
  final String content;
  final DateTime? createdAt;

  /// Remote actor URI, e.g. `https://g0v.social/users/somebody`.
  final String externalActorUri;

  /// Remote instance host, e.g. `g0v.social`.
  final String externalInstance;

  /// Assessed instance compliance: `compatible` for assessed allowlisted
  /// instances, else `unknown` (lower-ranked, surfaced as such).
  final String complianceLevel;

  /// Fixed external tier; never an Elix reputation tier.
  final String reputationTier;

  /// Source protocol, e.g. `activitypub`.
  final String origin;

  bool get isCompatible => complianceLevel == 'compatible';

  /// Best-effort actor handle (`@user@instance`) derived from the actor URI.
  String get actorHandle {
    final uri = Uri.tryParse(externalActorUri);
    if (uri == null) return externalActorUri;
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    final name = segments.isNotEmpty ? segments.last : uri.host;
    final instance = externalInstance.isNotEmpty ? externalInstance : uri.host;
    return '@$name@$instance';
  }
}

class AppViewExternalPage {
  const AppViewExternalPage({
    required this.items,
    this.nextCursor,
    this.hasMore = false,
  });

  final List<AppViewExternalItem> items;
  final String? nextCursor;
  final bool hasMore;
}
