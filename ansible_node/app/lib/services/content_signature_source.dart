/// External status comes only from explicit server or external-source markers.
bool isExternalServerRow(Map row) =>
    row['external'] == true ||
    row['is_external'] == true ||
    row['federated'] == true ||
    const ['activitypub', 'external', 'federated'].contains(row['origin']) ||
    (row['reputation_tier'] ?? row['author_reputation_tier']) ==
        'external_unverified';

class ServerContentSignature {
  const ServerContentSignature({
    required this.verified,
    required this.external,
    required this.authorDid,
    required this.content,
    required this.entityType,
  });
  final bool verified;
  final bool external;
  final String authorDid;
  final String content;
  final String entityType;
}

/// Bounded, in-memory record of signatures reported by server responses.
/// Legacy local projections use it only when the displayed item is identical.
class ServerContentSignatures {
  ServerContentSignatures._();

  static const _limit = 500;
  static final _entries = <String, ServerContentSignature>{};

  static void record(Map row) {
    final id = row['entity_id'];
    final type = row['entity_type'];
    if (id is! String || id.isEmpty || type is! String) return;
    if (!const ['post', 'comment', 'murmur', 'note'].contains(type)) return;
    final payload = row['payload'];
    if (payload is! Map) return;
    final content = type == 'murmur' || type == 'note'
        ? payload['body'] ?? payload['content']
        : payload['content'] ?? payload['body'];
    if (content is! String) return;
    _entries.remove(id);
    _entries[id] = ServerContentSignature(
      verified: row['sig_verified'] == true,
      external: isExternalServerRow(row),
      authorDid: (row['author_did'] ?? '').toString(),
      content: content,
      entityType: type,
    );
    while (_entries.length > _limit) {
      _entries.remove(_entries.keys.first);
    }
  }

  static ServerContentSignature? lookup({
    required String id,
    required String authorDid,
    required String content,
  }) {
    final entry = _entries[id];
    if (entry == null ||
        entry.authorDid != authorDid ||
        entry.content != content) {
      return null;
    }
    return entry;
  }
}
