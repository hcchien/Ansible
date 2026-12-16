// Offline group counts only. Never contacts a service.
import { randomInt, randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
import topics from './topics.json' with { type: 'json' };
export function drafts(start) {
  const closes_at = new Date(Date.parse(start) + 28 * 86400000).toISOString();
  return topics.map((t) => ({
    ...t,
    mode: 'consensus_v1',
    context: '由試辦主持團隊擬定的假設情境與種子，非既有政策或調查結果。請依題目情境作答。',
    source_urls: [],
    export_mode: 'aggregates_only',
    intent_id: randomUUID(),
    closes_at,
  }));
}
const domains = ['food', 'film'];
function order(arms, n) {
  const values = arms.flatMap((v) => Array(n).fill(v));
  for (let i = values.length - 1; i > 0; i--) {
    const j = randomInt(i + 1);
    [values[i], values[j]] = [values[j], values[i]];
  }
  return values;
}
export function assign() {
  return {
    topics: topics.map(() => order(['thread', 'results'], 5)),
    taste: Object.fromEntries(domains.map((k) => [k, order(['latest', 'near'], 30)])),
  };
}
const empty = (n) => ({ assigned: 0, passed: 0, ...n });
const taste = () => empty({ matched: 0, disclosureUnderstood: 0, reasonUnderstood: 0 });
export function blank() {
  return {
    incident: false,
    days: 0,
    topics: topics.map(() => ({
      thread: empty(),
      results: empty(),
      started: 0,
      finished: 0,
      silent: 0,
      visits: 0,
      shares: 0,
      followup: 0,
      organic: 0,
      prompted: 0,
      verifiedHours: null,
      allHours: null,
      statements: 0,
      comparable: 0,
      minorityShown: 0,
      reviews: 0,
      falseAlerts: 0,
      appeals: 0,
      reversed: 0,
    })),
    food: { latest: taste(), near: taste() },
    film: { latest: taste(), near: taste() },
  };
}
function check(ok) {
  if (!ok) throw Error('不接受個別資料、缺欄、無效計數或超過預定分派數');
}
function validate(o, shape) {
  if (shape === null && o === null) return;
  if (typeof shape === 'boolean') return check(typeof o === 'boolean');
  if (typeof shape === 'number' || shape === null) return check(Number.isSafeInteger(o) && o >= 0);
  check(
    o &&
      typeof o === 'object' &&
      Array.isArray(shape) === Array.isArray(o) &&
      Object.keys(o).length === Object.keys(shape).length,
  );
  for (const [k, v] of Object.entries(shape)) {
    check(Object.hasOwn(o, k));
    validate(o[k], v);
  }
}
const ratio = (n, d) => (d ? n / d : null);
const delta = (a, b) => (a === null || b === null ? null : Math.round((a - b) * 10000) / 100);
export function score(data) {
  validate(data, blank());
  let done = data.days >= 28,
    total = 0,
    finished = 0,
    thread = 0,
    results = 0,
    strong = 0;
  const detail = data.topics.map((t, i) => {
    for (const a of [t.thread, t.results]) {
      check(a.assigned <= 5 && a.passed <= a.assigned);
      done &&= a.assigned === 5;
    }
    check(
      t.silent <= t.finished &&
        t.finished <= t.started &&
        t.shares <= t.visits &&
        t.organic + t.prompted <= t.followup &&
        t.comparable <= t.statements &&
        t.falseAlerts <= t.reviews &&
        t.reversed <= t.appeals,
    );
    check(!t.comparable || t.verifiedHours !== null);
    if (t.comparable) strong++;
    total += t.started;
    finished += t.finished;
    thread += t.thread.passed;
    results += t.results.passed;
    return {
      title: topics[i].title,
      ...t,
      completion: ratio(t.finished, t.started),
      silentRate: ratio(t.silent, t.finished),
      shareRate: ratio(t.shares, t.visits),
      organicRate: ratio(t.organic, t.followup),
      comparableRate: ratio(t.comparable, t.statements),
    };
  });
  const baseline = ratio(
      thread,
      data.topics.reduce((n, t) => n + t.thread.assigned, 0),
    ),
    understanding = ratio(
      results,
      data.topics.reduce((n, t) => n + t.results.assigned, 0),
    ),
    gain = delta(understanding, baseline),
    completion = ratio(finished, total);
  const decision = (ok) =>
    data.incident ? '立即停止' : ok ? '達標，交人工複核' : '未達標，修訂後再測';
  const taste = {};
  for (const domain of domains) {
    const { latest, near } = data[domain];
    for (const a of [latest, near])
      check(
        a.assigned <= 30 &&
          [a.passed, a.matched, a.reasonUnderstood, a.disclosureUnderstood].every(
            (n) => n <= a.assigned,
          ),
      );
    const coverage = ratio(near.matched + latest.matched, near.assigned + latest.assigned);
    const lift = delta(ratio(near.passed, near.assigned), ratio(latest.passed, latest.assigned));
    taste[domain] = {
      latest,
      near,
      coverage,
      liftPoints: lift,
      decision:
        !data.incident && (near.assigned < 30 || latest.assigned < 30)
          ? data.days >= 28
            ? '收案不足，不擴大'
            : '待收案'
          : decision(coverage >= 0.4 && lift >= 10),
    };
  }
  return {
    detail,
    baseline,
    understanding,
    gainPoints: gain,
    completion,
    strong,
    decision:
      !data.incident && !done
        ? '待滿四週及完成分派'
        : decision(understanding >= 0.7 && gain >= 15 && completion >= 0.5 && strong >= 2),
    taste,
  };
}
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [cmd, arg] = process.argv.slice(2);
  const commands = {
    blank,
    assign,
    drafts: () => drafts(arg),
    score: () => score(JSON.parse(readFileSync(arg, 'utf8'))),
  };
  if (!Object.hasOwn(commands, cmd))
    throw Error('blank | assign | drafts ISO-date | score counts.json');
  console.log(JSON.stringify(commands[cmd](), null, 2));
}
