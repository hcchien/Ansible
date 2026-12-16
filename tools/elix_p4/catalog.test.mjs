import catalogs from './catalog.json' with { type: 'json' };
// Synthetic candidate catalogs only. No product catalog or allowlist changes.
import test from 'node:test';
import assert from 'node:assert/strict';
import { compare } from '../../ansible_distribution_frontend/src/taste.mjs';
import live from '../../ansible_relay/phoenix/priv/taste.json' with { type: 'json' };

test('production catalog stays within the manual baseline', () => {
  assert.deepEqual([...new Set(live.map((x) => x.domain))].sort(), ['film', 'food']);
});

for (const [domain, target, sibling, related] of catalogs) {
  test(domain + ' excludes the target family and ignores cross-domain evidence', () => {
    const ids = [target, sibling, 'one', 'two', 'three', 'four', 'five'];
    const items = ids.map((item_id, i) => ({ domain, item_id, family: i < 2 ? related : item_id }));
    const rows = ids.map((item_id, at) => ({
      domain,
      item_id,
      at,
      author: 'a',
      experienced: true,
      matching_opt_in: true,
      sentiment: 'like',
      disclosure: 'self',
      confirmed_aspects: {},
      post_id: item_id,
      version: 1,
    }));
    const reader = Object.fromEntries(
      rows.map((r) => [r.item_id, { sentiment: 'like', at: r.at }]),
    );
    const run = (reviews) => compare({ domain, target, items, reviews, reader });
    const [short] = run([...rows.slice(0, -1), { ...rows.at(-1), domain: 'film' }]);
    assert.equal(short.n, 4);
    assert.equal(short.kind, 'short');
    const [near] = run(rows);
    assert.equal(near.n, 5);
    assert.equal(near.kind, 'near');
    for (const change of [
      { matching_opt_in: false },
      { disclosure: 'paid' },
      { experienced: false },
    ]) {
      assert.deepEqual(run([...rows, { ...rows[0], ...change, version: 2, at: 20 }]), []);
    }
  });
}
