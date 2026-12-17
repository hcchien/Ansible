import test from 'node:test';
import assert from 'node:assert/strict';
import { analyze } from './analysis.mjs';
import { publish, close } from './disclosure.mjs';
import { cases, fixture, vote } from './fixtures.mjs';
import expected from './public.json' with { type: 'json' };
const first = (f) => analyze(f).verified_human.items[0];
const release = (f, history = []) =>
  publish(analyze(f), { history, as_of: '2026-12-15T08:00:00Z' });
for (const [index, c] of cases.entries())
  test('fixture ' + (index + 1), () => {
    const f = fixture(c);
    const r = analyze(f);
    assert.deepEqual(r.all_accounts, r.verified_human);
    assert.equal(first(f).classification, c.expect);
    if (index === 7) assert.equal(first(f).total.q, null);
    f.people.reverse();
    assert.deepEqual(analyze(f), r);
    assert.deepEqual(release(f).verified_human, index === 8 ? expected.ready : expected.hidden);
  });
test('cohort overlap, upgrade, anchor edits and withdrawal', () => {
  const f = fixture(cases[0]),
    before = first(f);
  f.people.push(...fixture({ a: [0, 1000, 1000], b: [0, 0, 0] }, 0, 'x').people);
  assert.deepEqual(first(f), before);
  assert.equal(analyze(f).all_accounts.n, 1040);
  f.people[40].tier = 2;
  assert.equal(analyze(f).verified_human.n, 40);
  f.people[40].answers.s = vote('agree');
  assert.equal(first(f).groups[2].e, 1);
  f.people[40].eligible = false;
  for (const p of f.people.slice(0, 12)) p.answers.anchor = vote('disagree');
  assert.equal(first(f).classification, 'other');
  for (const p of f.people.slice(0, 17)) p.answers.anchor.withdrawn = true;
  assert.ok(first(f).reason_codes.includes('high_ungrouped'));
  assert.equal(first(f).total.n, 40);
  f.people[0].answers.s.withdrawn = true;
  assert.equal(first(f).total.n, 39);
  f.statements[1].withdrawn = true;
  assert.equal(analyze(f).all_accounts.n, 0);
});
test('coverage, pass, group and participation boundaries', () => {
  const f = fixture({ a: [15, 15, 25], b: [15, 15, 25] });
  assert.equal(first(f).classification, 'cross_group_agree');
  f.people.push({ ...f.people[24], key: 'extra' });
  assert.deepEqual(first(f).reason_codes, ['high_pass']);
  const g = fixture({ a: [10, 10, 10], b: [20, 20, 20] });
  g.statements.push({ kind: 'ordinary', id: 'z', accepted: true });
  const item = () => analyze(g).all_accounts.items.find((i) => i.statement_id === 's');
  for (let i = 0; i < 70; i++)
    g.people.push({ key: 'z' + i, tier: 2, eligible: true, answers: { z: vote('pass') } });
  assert.equal(item().classification, 'cross_group_agree');
  g.people[30].answers.anchor = vote('agree');
  for (const p of g.people.slice(31, 64)) p.answers.anchor = vote('agree');
  assert.ok(item().reason_codes.includes('low_group_coverage'));
  g.people.push({ ...g.people[30], key: 'more' });
  assert.deepEqual(item().reason_codes, ['low_coverage']);
  assert.equal(
    first({ ...fixture(cases[0]), min_report_participants: 41 }).classification,
    'insufficient',
  );
  assert.equal(first({ ...fixture(cases[0]), min_group_size: 21 }).classification, 'other');
});
test('same score uses E then ID independent of order', () => {
  const f = fixture(cases[8]);
  for (const id of ['b', 'a', 'c']) {
    f.statements.push({ ...f.statements[1], id });
    for (const p of f.people) p.answers[id] = p.answers.s;
  }
  for (const i of [0, 1, 2, 30]) delete f.people[i].answers.a;
  const r = analyze(f);
  assert.deepEqual(
    r.all_accounts.items.map((i) => i.statement_id),
    ['b', 'c', 's', 'a'],
  );
  f.statements.reverse();
  f.people.reverse();
  assert.deepEqual(analyze(f), r);
});
test('no subtraction, differencing or withdrawal exception at close', () => {
  const f = fixture(cases[8]),
    old = analyze(f);
  f.people.push(...fixture({ a: [1, 1, 1], b: [0, 0, 0] }, 0, 'x').people);
  for (const r of Object.values(release(f))) assert.equal(r.items[0].classification, null);
  f.people.pop();
  f.people[0].answers.s = vote('disagree');
  assert.deepEqual(release(f, [old]).verified_human, expected.hidden);
  f.people[0].answers.s.withdrawn = true;
  assert.deepEqual(release(f, [old]).verified_human, expected.hidden);
  const g = fixture(cases[8]);
  g.people.push(...fixture({ a: [10, 40, 40], b: [10, 40, 40] }, 0, 'x').people);
  assert.equal(release(g).verified_human.items[0].different, true);
  const ungrouped = fixture(cases[8]);
  delete ungrouped.people[0].answers.anchor;
  assert.deepEqual(release(ungrouped).verified_human, expected.hidden);
});
test('N=29, exact 30% group coverage, 60% grouped and 40% skip', () => {
  const f = fixture({ a: [15, 15, 15], b: [15, 15, 15] });
  assert.equal(first(f).classification, 'cross_group_agree');
  f.people.pop();
  assert.equal(first(f).classification, 'insufficient');
  assert.deepEqual(release(f).verified_human, expected.hidden);
  const g = fixture({ a: [15, 15, 15], b: [15, 15, 15] });
  g.statements.push({ kind: 'ordinary', id: 'z', accepted: true });
  const item = () => analyze(g).all_accounts.items.find((i) => i.statement_id === 's');
  for (let i = 0; i < 70; i++)
    g.people.push({
      key: 'z' + i,
      tier: 2,
      eligible: true,
      answers: { z: vote('pass'), anchor: vote(i < 35 ? 'agree' : 'disagree') },
    });
  assert.equal(item().classification, 'cross_group_agree');
  for (const p of g.people.slice(30, 50)) {
    p.answers.s = vote('agree');
    p.answers.anchor = vote('pass');
  }
  assert.equal(item().classification, 'cross_group_agree');
  g.people[50].answers.s = vote('agree');
  delete g.people[50].answers.anchor;
  assert.equal(item().classification, 'other');
});
test('public difference threshold is exact and stale releases cannot bypass G', () => {
  const f = fixture(cases[8]);
  f.people.push(...fixture({ a: [18, 40, 40], b: [18, 40, 40] }, 1, 'extra').people);
  assert.equal(release(f).all_accounts.items[0].different, true);
  f.people[98].answers.s = vote('agree', 1);
  assert.equal(release(f).all_accounts.items[0].different, false);
  const old = analyze(f);
  for (const p of f.people.slice(0, 10)) p.answers.s = vote('disagree');
  const intermediate = analyze(f);
  assert.equal(release(f, [old]).verified_human.status, 'ready');
  for (const p of f.people.slice(0, 9)) p.answers.s = vote('agree');
  assert.deepEqual(release(f, [intermediate, old]).verified_human, expected.hidden);
});
test('no inferred grouping after qualification change, duplicates rejected', () => {
  const f = fixture(cases[8]);
  f.people[0].answers.anchor.tier = 0;
  assert.deepEqual(release(f).verified_human, expected.hidden);
  f.people.push(f.people[0]);
  assert.throws(() => analyze(f), /invalid_snapshot/);
});
test('close retains only a certified safe previous release and never after invalidation', () => {
  const f = fixture(cases[8]),
    last = release(f),
    history = [analyze(f)];
  const as_of = '2026-12-15T09:00:00Z';
  f.people[0].answers.s = vote('disagree');
  const held = close(analyze(f), { as_of, last, history, stillValid: true });
  assert.deepEqual(held.verified_human, { ...expected.ready, reason_codes: ['pending_changes'] });
  f.people[0].answers.s.withdrawn = true;
  const invalid = close(analyze(f), { as_of, last, history });
  assert.deepEqual(invalid.verified_human, { ...expected.hidden, as_of });
});

test('high trust is the union of still-valid Lv.2 and consented witnessed answers, with no duplicate counts', () => {
  const f = fixture(cases[0]);
  const p = (key, tier, currentWitness, castTier, castWitness, anchorWitness = true) => ({
    key, tier, witnessed: currentWitness, eligible: true,
    answers: {
      s: { ...vote('agree', castTier), tier: castTier, witnessed: castWitness },
      anchor: { ...vote('agree', castTier), tier: castTier, witnessed: anchorWitness },
    },
  });
  const active = p('active-witness', 1, true, 1, true, false);
  const dual = p('both-qualifications', 2, true, 2, true);
  const revoked = p('revoked', 1, false, 1, true);
  const late = p('qualified-later', 1, true, 1, false);
  const changedPath = p('different-path-at-each-time', 2, false, 1, true);
  const ineligible = { ...p('suspended', 1, true, 1, true), eligible: false };
  f.people.push(active, dual, revoked, late, changedPath, ineligible);
  let result = analyze(f);
  assert.equal(result.all_accounts.n, 45);
  assert.equal(result.verified_human.n, 42);
  assert.equal(result.verified_human.items[0].groups[2].agree, 1);
  active.witnessed = false;
  result = analyze(f);
  assert.equal(result.all_accounts.n, 45);
  assert.equal(result.verified_human.n, 41);
  assert.equal(publish(result, { as_of: '2026-12-17T00:00:00Z', algorithm_version: '1.1' }).verified_human.algorithm_version, '1.1');
});
