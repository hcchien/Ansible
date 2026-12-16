import { compare } from '../../ansible_distribution_frontend/src/taste.mjs';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const read = (file) => JSON.parse(readFileSync(new URL(file, import.meta.url)));
const items = read('../../ansible_relay/phoenix/priv/taste.json'),
  cases = read('cases.json');
for (const [i, c] of cases.entries())
  test(c.domain + ' ' + i + ' ' + c.expected.kind, () => {
    for (const reviews of [c.reviews, [...c.reviews].reverse()]) {
      const [{ n, m, kind }] = compare({ ...c, reviews, items });
      assert.deepEqual({ n, m, kind }, c.expected);
      assert.deepEqual(
        compare({ ...c, reviews, items, blocked: new Set([reviews[0].author]) }),
        [],
      );
    }
  });
import { suggest } from '../../ansible_distribution_frontend/src/taste_assist.mjs';
const models = read('../../ansible_relay/phoenix/priv/taste_examples.json');
for (const [domain, text, expected] of read('assist.json')) {
  test('local evidence ' + text, () => {
    assert.deepEqual(suggest(text, models[domain]), expected);
    assert.deepEqual(suggest(text, null), []);
  });
}
test('100 rewrites of same item do not generate evidence, no invented common reason', () => {
  const c = cases[0],
    r = c.reviews[0];
  const [x] = compare({
    ...c,
    items,
    reviews: Array.from({ length: 100 }, (_, i) => ({
      ...r,
      at: i,
      version: i + 1,
      confirmed_aspects: { flavor: 'like' },
    })),
  });
  assert.equal(x.n, 1);
  assert.deepEqual(x.evidence[0].reasons, []);
});
