import test from 'node:test';
import assert from 'node:assert/strict';
import { assign, drafts, blank, score } from './pilot.mjs';
import { createRequire } from 'node:module';
import { schemas } from '../consensus_p0/contract.mjs';
test('three draft topics validate without publication', () => {
  const require = createRequire(import.meta.url),
    ajv = new (require('ajv'))();
  require('ajv-formats')(ajv);
  const validate = ajv.compile(schemas.Create);
  const topics = drafts('2026-12-15T00:00:00Z');
  assert.equal(topics.length, 3);
  for (const t of topics) assert.ok(validate(t), JSON.stringify(validate.errors));
});
test('balanced allocation and incomplete data cannot pass', () => {
  const a = assign();
  for (const t of a.topics) assert.equal(t.filter((x) => x === 'results').length, 5);
  for (const arm of Object.values(a.taste))
    assert.equal(arm.filter((x) => x === 'near').length, 30);
  assert.equal(score(blank()).understanding, null);
  assert.equal(score(blank()).taste.food.decision, '待收案');
  assert.throws(() => score({ ...blank(), reader: [] }));
});
test('group thresholds include unmatched and unfinished readers and stop on incidents', () => {
  const b = blank();
  b.days = 28;
  for (const t of b.topics)
    Object.assign(t, {
      thread: { assigned: 5, passed: 3 },
      results: { assigned: 5, passed: 4 },
      verifiedHours: 3,
      started: 10,
      finished: 5,
      statements: 6,
      comparable: 1,
    });
  Object.assign(b.food.near, { assigned: 30, matched: 12, passed: 15 });
  Object.assign(b.food.latest, { assigned: 30, matched: 12, passed: 12 });
  assert.match(score(b).decision, /^達標/);
  assert.match(score(b).taste.food.decision, /^達標/);
  b.food.near.matched--;
  assert.match(score(b).taste.food.decision, /^未達標/);
  b.topics[1].comparable = b.topics[2].comparable = 0;
  assert.match(score(b).decision, /^未達標/);
  assert.match(score(b).taste.film.decision, /不足/);
  b.incident = true;
  assert.equal(score(b).taste.film.decision, '立即停止');
});
