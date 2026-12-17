// One consistent, current snapshot of one topic. No identity or event history.
const choices = ['agree', 'disagree', 'pass'];
const pct = (x, n) => (n ? Math.round((100 * x) / n) : null);
const fresh = () => ({ n: 0, agree: 0, disagree: 0, pass: 0, missing: 0 });
function finish(c) {
  c.e = c.agree + c.disagree;
  c.r = c.e + c.pass;
  c.q = pct(c.agree, c.e);
  c.coverage = pct(c.r, c.n);
  c.skip = pct(c.pass, c.r);
  return c;
}

function classify(total, [a, b], T, G) {
  const { n, e, r, agree, pass } = total;
  const result = (classification, reason_codes = [], score = [0, 1]) => ({
    classification,
    reason_codes,
    score,
  });
  if (n < T || e < T) return result('insufficient', ['insufficient_n']);
  if (10 * r < 3 * n) return result('insufficient', ['low_coverage']);
  if (5 * pass > 2 * r) return result('insufficient', ['high_pass']);
  const reasons = [];
  if ([a, b].some((c) => c.e < G)) reasons.push('small_group');
  if ([a, b].some((c) => 10 * c.e < 3 * c.n)) reasons.push('low_group_coverage');
  if (5 * (a.e + b.e) < 3 * e) reasons.push('high_ungrouped');
  if (!reasons.length) {
    for (const direction of ['agree', 'disagree']) {
      if ([total, a, b].every((c) => 4 * c[direction] >= 3 * c.e)) {
        const weaker = a[direction] * b.e <= b[direction] * a.e ? a : b;
        return result('cross_group_' + direction, [], [weaker[direction], weaker.e]);
      }
    }
    const gap = Math.abs(a.agree * b.e - b.agree * a.e);
    const den = a.e * b.e;
    if (
      5 * gap >= 2 * den &&
      [a, b].some((c) => 20 * c.agree >= 13 * c.e) &&
      [a, b].some((c) => 20 * c.agree <= 7 * c.e)
    )
      return result('polarized', [], [gap, den]);
  }
  return 5 * agree >= 2 * e && 5 * agree <= 3 * e
    ? result('overall_split', reasons, [-Math.abs(2 * agree - e), e])
    : result('other', reasons);
}

const sections = {
  cross_group_agree: 0,
  cross_group_disagree: 0,
  polarized: 1,
  overall_split: 2,
  other: 3,
  insufficient: 4,
};
function compare(a, b) {
  const diff = BigInt(b.score[0]) * BigInt(a.score[1]) - BigInt(a.score[0]) * BigInt(b.score[1]);
  return (
    sections[a.classification] - sections[b.classification] ||
    Number(diff) ||
    b.total.e - a.total.e ||
    (a.statement_id < b.statement_id ? -1 : a.statement_id > b.statement_id ? 1 : 0)
  );
}

export function analyze({ statements, people, min_report_participants = 30, min_group_size = 10 }) {
  const T = Math.max(30, min_report_participants),
    G = Math.max(10, min_group_size);
  const ids = statements
    .filter((s) => s.accepted && !s.withdrawn && s.kind === 'ordinary')
    .map((s) => s.id);
  const anchors = statements.filter((s) => s.kind === 'anchor' && s.accepted && !s.withdrawn);
  if (
    new Set(people.map((p) => p.key)).size !== people.length ||
    new Set(statements.map((s) => s.id)).size !== statements.length ||
    anchors.length > 1 ||
    !Number.isSafeInteger(T) ||
    !Number.isSafeInteger(G)
  )
    throw Error('invalid_snapshot');
  function cohort(verified) {
    const members = new Map();
    for (const p of people) {
      if (!p.eligible || (verified && p.tier !== 2 && p.witnessed !== true)) continue;
      function answer(id) {
        const v = Object.hasOwn(p.answers, id) && p.answers[id];
        return v?.accepted &&
          !v.withdrawn &&
          choices.includes(v.choice) &&
          (!verified ||
            (p.tier === 2 && v.tier === 2) ||
            (p.witnessed === true && v.witnessed === true))
          ? v.choice
          : 'missing';
      }
      if (!ids.some((id) => answer(id) !== 'missing')) continue;
      const anchor = anchors.length ? answer(anchors[0].id) : 'missing';
      members.set(p.key, { side: anchor === 'agree' ? 0 : anchor === 'disagree' ? 1 : 2, answer });
    }
    const items = ids
      .map((statement_id) => {
        const total = fresh(),
          groups = [fresh(), fresh(), fresh()];
        const cells = new Map();
        for (const [key, { side, answer }] of members) {
          const value = answer(statement_id);
          cells.set(key, side + ':' + value);
          for (const c of [total, groups[side]]) {
            c.n++;
            c[value]++;
          }
        }
        groups.forEach(finish);
        return {
          statement_id,
          total: finish(total),
          groups,
          cells,
          ...classify(total, groups, T, G),
        };
      })
      .sort(compare);
    return { n: members.size, items };
  }
  return { T, G, verified_human: cohort(true), all_accounts: cohort(false) };
}
