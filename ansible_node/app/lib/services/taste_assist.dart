// Keep this local classifier in sync with taste_assist.mjs via assist.json.
Set<String> _grams(String s) => {
  for (int i = 1; i < s.length; i++) s.substring(i - 1, i + 1),
};
List<List<String>> suggestTaste(String text, Map? model) {
  if (model == null ||
      text.isEmpty ||
      text.length > 500 ||
      RegExp('才怪|呵呵|反串|諷刺|[？?🙃]|真是|笑死').hasMatch(text)) {
    return [];
  }
  final out = <List<String>>[];
  for (final clause in text.split(RegExp(r'[，,。；;！!\n]'))) {
    final quote = clause.trim();
    if (quote.isEmpty ||
        RegExp('[不沒無非未]').hasMatch(quote.replaceAll('無聊', ''))) {
      continue;
    }
    final input = _grams(quote);
    final found = <List<String>>[];
    int hits = 0;
    for (final aspect in model.keys) {
      for (final (i, phrases) in (model[aspect] as List).indexed) {
        for (final phrase in phrases.split(' ')) {
          final features = _grams(phrase);
          final score =
              2 *
              features.intersection(input).length /
              (input.length + features.length);
          if (quote.contains(phrase)) {
            hits++;
          }
          if (score >= 0.5 && input.containsAll(features)) {
            found.add([aspect, i == 0 ? 'like' : 'dislike', quote]);
          }
        }
      }
    }
    if (hits == 1 && found.length == 1) {
      out.add(found.first);
    }
  }
  return out;
}
