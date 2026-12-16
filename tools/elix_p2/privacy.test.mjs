import test from 'node:test';
import assert from 'node:assert/strict';
import { summary, results } from '../../ansible_distribution_frontend/src/consensus_view.mjs';
import { analyze } from '../consensus_p0/analysis.mjs';
import { publish } from '../consensus_p0/disclosure.mjs';
import { fixture, cases } from '../consensus_p0/fixtures.mjs';
import mock from '../consensus_p0/mock.json' with { type: 'json' };
test('SSR suppresses small or subtractable groups for both cohorts', () => {
  const small = fixture({ a: [12, 15, 15], b: [10, 14, 14] });
  const nearly = fixture(cases[8]);
  nearly.people.push(...fixture({ a: [0, 1, 1], b: [0, 0, 0] }, 0, 'extra').people);
  for (const f of [small, fixture(cases[5]), fixture(cases[6]), nearly]) {
    const pair = publish(analyze(f), { as_of: '2026-12-15T00:00:00Z' });
    for (const report of Object.values(pair)) {
      const topic = { ...mock.topic, board: 'general', report };
      const html = summary(topic) + results(topic);
      assert.doesNotMatch(html, /共同認同|整體同意率 |我的回應|participant_key|ciphertext|[0-9]%/);
      assert.equal(report.participant_count, null);
    }
  }
});
test('transfer, revocation, last withdrawal and non-vote events', () => {
  const x = fixture(cases[8]);
  const old = x.people[0];
  const fresh = { ...old, key: 'new', answers: { ...old.answers } };
  old.eligible = false;
  x.people.push(fresh);
  const count = () => analyze(x).verified_human.n;
  assert.equal(count(), 80);
  fresh.answers.s = { ...fresh.answers.s, withdrawn: true };
  fresh.replies = [{ text: 'agree' }];
  fresh.likes = 10;
  assert.equal(count(), 79);
  fresh.answers.s.withdrawn = false;
  fresh.tier = 0;
  assert.equal(count(), 79);
  assert.equal(analyze(x).all_accounts.n, 80);
});
