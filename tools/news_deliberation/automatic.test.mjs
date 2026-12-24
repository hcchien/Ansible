import test from 'node:test';
import assert from 'node:assert/strict';
import { selectTopic, assemble, reconcile, automatic } from './automatic.mjs';
import { requestBody } from './gemini.mjs';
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

test('one Gemini request binds one focus to each cited title regardless of order', () => {
  const body = requestBody({ topic: '公車', titles: Object.values(fixture.evidence).map((d) => d.text) });
  const schema = body.generationConfig.responseSchema;
  assert.ok(schema.required.includes('source_focus'));
  assert.deepEqual(schema.properties.source_focus.items.properties.ref.enum, ['A', 'B']);
  const { language, duplicate_candidates, context, source_focus, ...base } = fixture.response;
  const run = (rows) => assemble({
    candidates: [{ finishReason: 'STOP', content: { parts: [
      { text: JSON.stringify({ ...base, source_focus: rows }) },
    ] } }],
  }, { evidence: { ...fixture.evidence, C: { text: '額外報導' } } });
  const [a, b] = source_focus;
  assert.deepEqual(run([b, a]).source_focus, [b, a]);
  for (const invalid of [
    undefined, [a], [a, { ...b, ref: 'A' }], [a, { ...b, ref: 'C' }],
    [a, { ...b, focus: '輪班通勤需求' }], [a, { ...b, focus: '成本增加１００元' }],
    [a, { ...b, focus: '成本 https://example.org' }], [a, { ...b, focus: '成本'.repeat(41) }],
    [a, { ...b, url: 'https://example.org' }],
  ]) assert.throws(() => run(invalid), /invalid_draft|invalid_focus_reference|unsupported_focus/);
});
