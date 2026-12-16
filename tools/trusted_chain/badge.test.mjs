import { communityBadge } from '../../ansible_distribution_frontend/src/community_badge.mjs';
import test from 'node:test';
import assert from 'node:assert/strict';
import { compare } from '../../ansible_distribution_frontend/src/taste.mjs';
import { analyze } from '../consensus_p0/analysis.mjs';
import { fixture, cases } from '../consensus_p0/fixtures.mjs';
import taste from '../taste/cases.json' with { type: 'json' };
import items from '../../ansible_relay/phoenix/priv/taste.json' with { type: 'json' };
test('only current opt-in is shown', async () => {
  assert.equal(await communityBadge(async () => ({ community_verified: true })), '社群見證');
  for (const x of [
    null,
    {},
    { community_verified: false },
    { community_verified: true, trust_tier: 2 },
  ])
    assert.equal(await communityBadge(() => x), '');
  assert.equal(
    await communityBadge(() => {
      throw Error();
    }),
    '',
  );
});
test('CV never grants a verified vote or influences ranking', () => {
  const f = fixture(cases[0], 0);
  const before = analyze(f);
  for (const p of f.people) p.community_verified = true;
  assert.deepEqual(analyze(f), before);
  const sample = { ...taste[0], items };
  const ranks = ({ reviews, ...a }) =>
    compare({ ...a, reviews }).map(({ author, n, m, kind, score }) => [author, n, m, kind, score]);
  assert.deepEqual(
    ranks(sample),
    ranks({ ...sample, reviews: sample.reviews.map((r) => ({ ...r, community_verified: true })) }),
  );
});
