import 'dart:math';

typedef TasteRow = Map<String, dynamic>;
typedef Comparison = ({
  String author,
  String kind,
  int n,
  int m,
  double score,
  TasteRow lead,
  List<TasteRow> evidence,
});

List<Comparison> compareTaste({
  required String domain,
  required List items,
  required List reviews,
  required Map reader,
  String? target,
  String? owner,
  Set<String> blocked = const {},
}) {
  final catalog = {
    for (final i in items)
      if (i['domain'] == domain) i['item_id']: i['family'] ?? i['item_id'],
  };
  if (target != null && !catalog.containsKey(target)) {
    return [];
  }
  final authors = <String, Map<String, TasteRow>>{};
  for (final TasteRow r in reviews) {
    final String id = r['item_id'], author = r['author'];
    if (r['domain'] != domain ||
        !catalog.containsKey(id) ||
        blocked.contains(author) ||
        owner == author) {
      continue;
    }
    final latest = authors.putIfAbsent(author, () => {}), old = latest[id];
    if (old == null ||
        r['at'] > old['at'] ||
        r['at'] == old['at'] && r['version'] > old['version']) {
      latest[id] = r;
    }
  }
  final out = <Comparison>[];
  int recent(TasteRow a, TasteRow b) {
    final int t = b['at'].compareTo(a['at']);
    return t != 0 ? t : a['post_id'].compareTo(b['post_id']);
  }

  for (final entry in authors.entries) {
    final rows =
        entry.value.values
            .where(
              (r) =>
                  r['experienced'] == true &&
                  r['matching_opt_in'] == true &&
                  r['pending'] != true &&
                  ['self', 'independent'].contains(r['disclosure']) &&
                  ['like', 'dislike'].contains(r['sentiment']),
            )
            .toList()
          ..sort(recent);
    final lead = rows
        .where((r) => target == null || r['item_id'] == target)
        .firstOrNull;
    if (lead == null) {
      continue;
    }
    final pairs = <String, TasteRow>{};
    for (final r in rows) {
      final id = r['item_id'], family = catalog[id], mine = reader[id];
      if (family == catalog[target] ||
          !['like', 'dislike'].contains(mine?['sentiment'])) {
        continue;
      }
      final at = max<int>(r['at'], mine['at']), prev = pairs[family];
      if (prev != null &&
          (prev['at'] > at ||
              prev['at'] == at && prev['id'].compareTo(id) <= 0)) {
        continue;
      }
      final reasons = <String, bool>{
        for (final k in r['confirmed_aspects'].keys)
          if (mine['confirmed_aspects']?[k] != null)
            k: mine['confirmed_aspects'][k] == r['confirmed_aspects'][k],
      };
      pairs[family] = {
        'at': at,
        'id': id,
        'same': mine['sentiment'] == r['sentiment'],
        'r': r,
        'reasons': reasons,
      };
    }
    final n = pairs.length,
        m = pairs.values.where((p) => p['same'] == true).length;
    out.add((
      author: entry.key,
      kind: n < 5
          ? 'short'
          : m / n >= .7
          ? 'near'
          : m / n <= .3
          ? 'explore'
          : 'other',
      n: n,
      m: m,
      score: (m + 2) / (n + 4),
      lead: lead,
      evidence: pairs.values.toList(),
    ));
  }
  return out..sort((a, b) {
    if (a.kind != b.kind) {
      return a.kind.compareTo(b.kind);
    }
    if (a.kind == 'short') {
      return recent(a.lead, b.lead);
    }
    final diff = a.kind == 'near'
        ? b.score.compareTo(a.score)
        : a.kind == 'explore'
        ? a.score.compareTo(b.score)
        : 0;
    if (diff != 0) {
      return diff;
    }
    return a.n == b.n ? recent(a.lead, b.lead) : b.n.compareTo(a.n);
  });
}
