// Synthetic release oracle. History contains every previously exposed pair
// for this statement, including releases later invalidated.
const cohorts = ['verified_human', 'all_accounts'];
const counts = (cells) => {
  const n = new Map();
  for (const value of cells.values()) n.set(value, (n.get(value) ?? 0) + 1);
  return n;
};
function safeCells(cells, G) {
  const n = counts(cells);
  if ([...n.values()].some((x) => x < G)) return false;
  for (const side of [0, 1, 2]) {
    const present = ['agree', 'disagree', 'pass'].some((v) => n.has(side + ':' + v));
    if (present && (!n.has(side + ':agree') || !n.has(side + ':disagree'))) return false;
  }
  return true;
}
function partition(pair) {
  const [verified, all] = pair;
  const extra = new Map(all.cells);
  for (const [key, value] of verified.cells) {
    if (extra.get(key) !== value) return null;
    extra.delete(key);
  }
  return [verified.cells, extra];
}
function safeDelta(now, old, G) {
  const keys = new Set([...now.keys(), ...old.keys()]);
  const moves = new Map();
  for (const k of keys)
    if (now.get(k) !== old.get(k)) {
      moves.set(k, JSON.stringify([old.get(k), now.get(k)]));
    }
  if ([...counts(moves).values()].some((x) => x < G)) return false;
  const a = counts(now),
    b = counts(old);
  return [...new Set([...a.keys(), ...b.keys()])].every((k) => {
    const delta = Math.abs((a.get(k) ?? 0) - (b.get(k) ?? 0));
    return !delta || delta >= G;
  });
}
const select = (snapshot, id) =>
  cohorts.map((c) => snapshot[c].items.find((i) => i.statement_id === id));
function safe(pair, G, history, id) {
  const parts = partition(pair);
  if (!parts || !parts.every((c) => safeCells(c, G))) return false;
  if (
    pair.some(
      (i) =>
        i.total.n &&
        (i.classification === 'insufficient' || i.groups.slice(0, 2).some((g) => g.e < G)),
    )
  )
    return false;
  return history.every((snapshot) => {
    const old = select(snapshot, id);
    if (old.some((i) => !i)) return false;
    const prev = partition(old);
    return (
      prev && [...parts, pair[1].cells].every((c, i) => safeDelta(c, [...prev, old[1].cells][i], G))
    );
  });
}

// Return fresh allowlisted objects, never the internally ranked order.
export function publish(snapshot, { as_of, history = [], blocked = null, algorithm_version = "1.0" } = {}) {
  const ids = snapshot.all_accounts.items.map((i) => i.statement_id).sort();
  const reports = {};
  for (const cohort of cohorts) {
    reports[cohort] = {
      mode: 'consensus_v1',
      algorithm_version,
      cohort,
      as_of,
      status: blocked?.status ?? 'insufficient',
      participant_count: null,
      reason_codes: blocked ? [blocked.reason] : [],
      items: [],
    };
  }
  if (blocked) return reports;
  for (const id of ids) {
    const pair = select(snapshot, id);
    const ok = safe(pair, snapshot.G, history, id);
    const [v, a] = pair.map((i) => i.total);
    cohorts.forEach((cohort, index) => {
      const report = reports[cohort],
        item = pair[index],
        t = item.total;
      const show = ok && t.n >= snapshot.T && t.e >= snapshot.T;
      if (show) {
        report.status = 'ready';
        report.participant_count = t.n;
      }
      report.items.push({
        statement_id: id,
        classification: show ? item.classification : null,
        agree: show ? t.agree : null,
        disagree: show ? t.disagree : null,
        pass: show ? t.pass : null,
        groups: show
          ? item.groups.slice(0, 2).map((g, j) => ({
              side: j ? 'disagree' : 'agree',
              agree: g.agree,
              decisive: g.e,
            }))
          : null,
        different:
          show && v.e >= snapshot.T && a.e >= snapshot.T
            ? 100 * Math.abs(v.agree * a.e - a.agree * v.e) >= 15 * v.e * a.e
            : null,
        reason_codes: show ? item.reason_codes : ['privacy_suppressed'],
      });
    });
  }
  return reports;
}

// A caller may retain the WHOLE last approved pair on a small edit batch.
// Never merge fresh totals with stale items. Default to invalidation.
export function close(snapshot, { as_of, history, last, stillValid = false, blocked = null }) {
  const current = publish(snapshot, { as_of, history, blocked });
  if (
    !blocked &&
    stillValid &&
    last &&
    history?.length &&
    cohorts.some(
      (c) =>
        last[c].status === 'ready' &&
        current[c].items.some(
          (item) =>
            item.classification === null &&
            last[c].items.some(
              (old) => old.statement_id === item.statement_id && old.classification !== null,
            ),
        ),
    )
  ) {
    return Object.fromEntries(
      cohorts.map((c) => [c, { ...last[c], reason_codes: ['pending_changes'] }]),
    );
  }
  return current;
}
