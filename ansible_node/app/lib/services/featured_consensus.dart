/// Select a public featured topic without exposing unpublished participation.
/// Must match Web's featuredConsensus: safe high-trust counts, newest fallback.
Map<String, dynamic>? featuredConsensus(
  Map<String, dynamic> directory,
  Set<String> allowedBoardIds, {
  Set<String> excludedIds = const {},
}) {
  final candidates = <Map<String, dynamic>>[];
  final boards = directory['boards'];
  if (boards is! List) return null;
  for (final b in boards.whereType<Map>()) {
    final board = b['id'];
    final standalone = board == 'elix:public' && b['standalone'] == true;
    if (board is! String || (!standalone && !allowedBoardIds.contains(board))) {
      continue;
    }
    final topics = b['topics'];
    if (topics is! List) continue;
    for (final t in topics.whereType<Map>()) {
      final id = t['id'], title = t['title'];
      if (t['status'] != 'collecting' ||
          id is! String ||
          excludedIds.contains(id) ||
          title is! String ||
          title.trim().isEmpty) {
        continue;
      }
      final report = t['report'];
      final rawCount =
          report is Map &&
              report['status'] == 'ready' &&
              report['cohort'] == 'verified_human'
          ? report['participant_count']
          : null;
      final count = rawCount is int && rawCount > 0 ? rawCount : null;
      candidates.add({
        'board': board,
        'id': id,
        'title': title,
        'prompt': t['prompt']?.toString() ?? '',
        'boardTitle': (b['title'] ?? t['board_title'])?.toString() ?? '',
        'scope': b['scope'] == 'public' ? 'public' : 'board',
        'count': count,
        'created': t['created'] is int ? t['created'] : 0,
        if (t.containsKey('reports')) ...{
          'reports': t['reports'],
          'status': t['status'],
          'statements': t['statements'],
          'min_post_tier': t['min_post_tier'],
        },
      });
    }
  }
  candidates.sort((a, b) {
    final count = ((b['count'] as int?) ?? -1).compareTo(
      (a['count'] as int?) ?? -1,
    );
    if (count != 0) return count;
    final age = (b['created'] as int).compareTo(a['created'] as int);
    if (age != 0) return age;
    final id = (a['id'] as String).compareTo(b['id'] as String);
    return id != 0
        ? id
        : (a['board'] as String).compareTo(b['board'] as String);
  });
  return candidates.isEmpty ? null : candidates.first;
}
