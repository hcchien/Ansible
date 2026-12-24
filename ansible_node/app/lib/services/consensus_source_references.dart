/// Backward-compatible public references. Metadata may enrich only a URL
/// already listed in the topic; never infer a viewpoint from a URL.
List<Map<String, String>> consensusSourceReferences(Map<String, dynamic> t) {
  final rawUrls = t['source_urls'];
  final rawRefs = t['source_references'];
  final refs = rawRefs is List ? rawRefs.whereType<Map>().toList() : <Map>[];
  if (rawUrls is! List) return [];
  final seen = <String>{};
  final result = <Map<String, String>>[];
  for (final raw in rawUrls.whereType<String>()) {
    final u = Uri.tryParse(raw);
    if (u == null ||
        u.scheme != 'https' ||
        u.host.isEmpty ||
        u.userInfo.isNotEmpty ||
        !seen.add(raw)) {
      continue;
    }
    final match = refs.where((r) => r['url'] == raw).firstOrNull;
    result.add({
      'url': raw,
      'host': u.host,
      'title': match?['title'] is String ? match!['title'] as String : u.host,
      'publisher': match?['publisher'] is String
          ? match!['publisher'] as String
          : u.host,
      if (match?['viewpoint'] is String)
        'viewpoint': match!['viewpoint'] as String,
    });
  }
  return result;
}
