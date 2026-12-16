// Nearest labelled phrase by character-bigram Dice similarity.
// Model is public and already loaded. No remote inference or persistence.
export function suggest(text, model) {
  if (!model || !text || text.length > 500 || /才怪|呵呵|反串|諷刺|[？?🙃]|真是|笑死/.test(text))
    return [];
  const out = [];
  for (const clause of text.split(/[，,。；;！!\n]/)) {
    const quote = clause.trim();
    if (!quote || /[不沒無非未]/.test(quote.replaceAll('無聊', ''))) continue;
    const input = grams(quote);
    const found = [];
    let hits = 0;
    for (const [aspect, examples] of Object.entries(model)) {
      for (const [i, phrases] of examples.entries()) {
        for (const phrase of phrases.split(' ')) {
          const features = grams(phrase);
          const score =
            (2 * [...features].filter((f) => input.has(f)).length) / (input.size + features.size);
          if (quote.includes(phrase)) hits++;
          if (score >= 0.5 && [...features].every((f) => input.has(f)))
            found.push([aspect, i ? 'dislike' : 'like', quote]);
        }
      }
    }
    if (hits === 1 && found.length === 1) out.push(found[0]);
  }
  return out;
}
function grams(s) {
  return new Set(
    s
      .split('')
      .slice(1)
      .map((_, i) => s.slice(i, i + 2)),
  );
}
