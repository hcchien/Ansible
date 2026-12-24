// Only rank using the already-published high-trust participant count.
// Suppressed, unavailable, or under-review counts never participate in ranking.
// If no active topic has a published count, use the newest active topic.
export function featuredConsensus(directory, allowedBoardIds, excludedIds = new Set()) {
  const valid = [];
  for (const b of directory?.boards ?? []) {
    const standalone = b.id === 'elix:public' && b.standalone === true;
    if (!standalone && !allowedBoardIds.has(b.id)) continue;
    for (const t of b.topics ?? []) {
      if (t.status !== 'collecting' || typeof t.id !== 'string' || excludedIds.has(t.id) ||
          typeof t.title !== 'string' || !t.title.trim()) continue;
      const report = t.report;
      const count = report?.status === 'ready' &&
        report.cohort === 'verified_human' &&
        Number.isSafeInteger(report.participant_count) && report.participant_count > 0
        ? report.participant_count : null;
      valid.push({
        board: b.id, id: t.id, title: t.title, prompt: String(t.prompt ?? ''),
        boardTitle: String(b.title ?? t.board_title ?? ''), scope: b.scope === 'public' ? 'public' : 'board',
        count, created: Number.isSafeInteger(t.created) ? t.created : 0,
      });
    }
  }
  valid.sort((a, b) => (b.count ?? -1) - (a.count ?? -1) ||
    b.created - a.created || a.id.localeCompare(b.id) || a.board.localeCompare(b.board));
  return valid[0] ?? null;
}

// A fast featured response must not race the visible highlights (including
// SSR seeds). Read the displayed IDs only after the adjacent widget settles.
export async function featuredAfterHighlights(directory, allowed, highlights) {
  const [data] = await Promise.all([directory, highlights?.ready]);
  const excluded = new Set(
    [...(highlights?.querySelectorAll('[data-topic-id]') ?? [])].map(e => e.dataset.topicId),
  );
  return featuredConsensus(data, allowed, excluded);
}
