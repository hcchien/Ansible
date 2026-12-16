export function compare({ domain, reader, reviews, target, items, blocked = new Set(), owner }) {
  const catalog = new Map(
    items.filter((i) => i.domain === domain).map((i) => [i.item_id, i.family || i.item_id]),
  );
  if (target && !catalog.has(target)) return [];
  const authors = new Map();
  for (const r of reviews) {
    if (
      r.domain !== domain ||
      !catalog.has(r.item_id) ||
      blocked.has(r.author) ||
      r.author === owner
    )
      continue;
    if (!authors.has(r.author)) authors.set(r.author, new Map());
    const latest = authors.get(r.author),
      old = latest.get(r.item_id);
    if (!old || r.at > old.at || (r.at === old.at && r.version > old.version))
      latest.set(r.item_id, r);
  }
  const out = [];
  for (const [author, latest] of authors) {
    const pairs = new Map();
    const rows = [...latest.values()]
      .filter(
        (r) =>
          r.experienced &&
          r.matching_opt_in &&
          !r.pending &&
          ['self', 'independent'].includes(r.disclosure) &&
          ['like', 'dislike'].includes(r.sentiment),
      )
      .sort((a, b) => b.at - a.at || asc(a.post_id, b.post_id));
    const lead = target ? rows.find((r) => r.item_id === target) : rows[0];
    if (!lead) continue;
    for (const r of rows) {
      const id = r.item_id,
        family = catalog.get(id),
        mine = reader[id];
      if (family === catalog.get(target) || !['like', 'dislike'].includes(mine?.sentiment))
        continue;
      const at = Math.max(mine.at, r.at),
        prev = pairs.get(family);
      if (prev && (prev.at > at || (prev.at === at && prev.id <= id))) continue;
      const reasons = Object.keys(r.confirmed_aspects)
        .filter((k) => mine.confirmed_aspects?.[k])
        .map((k) => [k, mine.confirmed_aspects[k] === r.confirmed_aspects[k]]);
      pairs.set(family, { id, at, r, same: mine.sentiment === r.sentiment, reasons });
    }
    const evidence = [...pairs.values()],
      n = evidence.length,
      m = evidence.filter((x) => x.same).length;
    out.push({
      author,
      lead,
      evidence,
      n,
      m,
      score: (m + 2) / (n + 4),
      kind: n < 5 ? 'short' : m / n >= 0.7 ? 'near' : m / n <= 0.3 ? 'explore' : 'other',
    });
  }
  return out.sort(
    (a, b) =>
      asc(a.kind, b.kind) ||
      (a.kind === 'explore' ? a.score - b.score : a.kind === 'near' ? b.score - a.score : 0) ||
      (a.kind === 'short' ? 0 : b.n - a.n) ||
      b.lead.at - a.lead.at ||
      asc(a.lead.post_id, b.lead.post_id),
  );
}
function asc(a, b) {
  return a < b ? -1 : a > b ? 1 : 0;
}
