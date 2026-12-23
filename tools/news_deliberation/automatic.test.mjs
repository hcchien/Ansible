import test from 'node:test';
import assert from 'node:assert/strict';
import { selectTopic, assemble, reconcile, automatic } from './automatic.mjs';
import { readFileSync } from 'node:fs';
const fixture = JSON.parse(readFileSync(new URL('./example.json', import.meta.url)));
test('policy needs two signals and excludes sensitive incidents', () => {
  assert.equal(selectTopic(['交通政策試辦', '公車準點']), null);
  assert.equal(selectTopic(['交通政策試辦', '涉案人士提修法']), null);
  assert.ok(selectTopic(['交通政策試辦', '公車補助規劃']));
});
test('cloud validation binds quote context to approved evidence only', () => {
  const { language, duplicate_candidates, context, ...proposal } = fixture.response;
  const result = () => ({
    candidates: [{ finishReason: 'STOP', content: { parts: [{ text: JSON.stringify(proposal) }] } }],
  });
  assert.ok(assemble(result(), fixture).context.includes(fixture.evidence.A.text));
  proposal.evidence_refs = ['A', 'C'];
  assert.throws(() => assemble(result(), fixture), /invalid_citation/);
});
test('incomplete or overlapping jobs never call the model', async () => {
  const db = { query: async () => ({ rows: [{ locked: false }] }) };
  await assert.rejects(automatic(db, null, [], undefined, null), /missing_batch/);
  await assert.rejects(automatic(db, null, [], 'mesh-feed-batch-abc', null), /already_running/);
});
test('expired cursors trigger a rebuild and invalidation in one transaction', async () => {
  const calls = [];
  const db = {
    query: async (q, args) => {
      calls.push([q, args]);
      return { rows: [{ cursor_token: 'stale' }], rowCount: 1 };
    },
  };
  const get = async (url) => {
    if (url.includes('cursor=stale')) throw Error('expired_cursor');
    return { items: [], cursor: 'fresh', has_more: false };
  };
  assert.equal(await reconcile(db, get), 1);
  assert.equal(calls[2][0], 'BEGIN');
  assert.deepEqual(calls[3][1], ['[]', true]);
  assert.deepEqual(calls[4][1], ['fresh']);
  assert.equal(calls[5][0], 'COMMIT');
});
test('invalid page never advances durable cursor', async () => {
  const db = {
    query: async (q) => {
      assert.doesNotMatch(q, /UPDATE editorial.sync/);
      return { rows: [{ cursor_token: '' }] };
    },
  };
  await assert.rejects(
    reconcile(db, async () => ({ items: [{}], cursor: 'fresh', has_more: false })),
    /bad_event/,
  );
});
