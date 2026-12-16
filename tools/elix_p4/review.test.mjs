import test from 'node:test';
import assert from 'node:assert/strict';
import { blank } from '../elix_p2/pilot.mjs';
import { review } from './review.mjs';

function fixture() {
  const data = blank();
  for (const group of [data.food, data.film]) {
    Object.assign(group.latest, { assigned: 30, matched: 12, passed: 10 });
    Object.assign(group.near, { assigned: 30, matched: 12, passed: 13 });
  }
  return data;
}
test('no recruitment or insufficient sample only yields counts', () => {
  const data = blank();
  assert.equal(review(data).film.coverage, null);
  data.days = 28;
  data.food.near.assigned = 29;
  data.food.near.passed = 29;
  const { food } = review(data);
  assert.match(food.decision, /不足/);
  assert.equal(food.nearHelpful, null);
  assert.equal(food.liftPoints, null);
});
test('40% and +10 points qualify only for review, independently', () => {
  const data = fixture();
  data.film.latest.matched--;
  const { food, film } = review(data);
  assert.equal(food.coverage, 0.4);
  assert.equal(food.liftPoints, 10);
  assert.equal(food.nearHelpful, 13 / 30);
  assert.match(food.decision, /人工複核/);
  assert.match(film.reasons[0], /覆蓋/);
  data.film.near.passed--;
  assert.equal(review(data).film.reasons.length, 2);
});
test('incidents override thresholds and unknown or identifying fields are rejected', () => {
  const data = fixture();
  data.incident = true;
  for (const result of Object.values(review(data))) {
    assert.equal(result.decision, '立即停止');
    assert.equal(result.coverage, null);
  }
  assert.throws(() => review({ ...data, politics: data.food }));
  data.food.latest.did = 'example';
  assert.throws(() => review(data));
});
