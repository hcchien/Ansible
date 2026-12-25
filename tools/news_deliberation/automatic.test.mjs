import test from 'node:test';
import assert from 'node:assert/strict';
import { selectTopic, assemble, reconcile, automatic, sharedPhrases } from './automatic.mjs';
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

const chips = [
  ['川普將簽晶片出口管制法案、北京揚言反制', '半導體業者再添變數，川普將簽署晶片出口管制法案'],
  ['川普：很快會簽署晶片出口管制法案', '川普證實「很快簽署晶片出口管制法案」中國揚言反制'],
];

test('only corroborated headline phrases link different events', () => {
  const phrases = (titles) => sharedPhrases(titles.map((text, group) => ({ group: String(group), text })));
  const first = phrases(chips[0]);
  assert.ok(first.has('晶片出口管制法案'));
  assert.ok([...phrases(chips[1])].some(x => first.has(x)));
  assert.equal(sharedPhrases(chips[0].map(text => ({ group: 'same', text }))).size, 0);
  const other = phrases(['報復美方 大陸喊擴大稀土出口管制', '中國擬擴大稀土出口管制']);
  assert.ok(![...other].some(x => first.has(x)));
});

test('closed revisions and split clusters do not spend another Gemini request', async () => {
  const uuid = n => '10000000-0000-4000-8000-' + String(n).padStart(12, '0');
  const sources = ['a','b','c','d'].map(id => ({ id, group: id }));
  const valid_until = new Date(Date.now() + 3600000).toISOString();
  const events = [0,1,2].map(i => ({
    event_id: uuid(i), revision: 8, limited_sources: false, publisher_count: 4, valid_until,
  }));
  const get = async path => {
    const page = { cursor: 'current', has_more: false, items: [] };
    if (path.startsWith('/v1/candidates')) return { items: events };
    if (!path.includes('/articles')) return page;
    const i = events.findIndex(e => path.includes(e.event_id));
    assert.ok(i > 0);
    return { ...page, ...events[i], state: 'active', items: sources.map(({id}, j) => ({
      event_id: uuid(i), id: uuid(10*i+j), revision: 1, source_id: id, rights: 'link',
      canonical_url: 'https://example.org/' + i + id, valid_until,
      title: chips[i-1][j%2],
    })) };
  };
  let calls = 0;
  const db = { query: async q => {
    if (q.includes('pg_try_advisory_lock')) return { rows: [{ locked: true }] };
    if (q.includes('SELECT cursor_token')) return { rows: [{ cursor_token: '' }] };
    if (q.startsWith('SELECT event_id')) return { rows: [{ event_id: uuid(0) }] };
    return { rows: [], rowCount: 1 };
  }};
  const stats = await automatic(db, get, sources, 'mesh-feed-batch-split', async () => {
    calls++;
    const { language, duplicate_candidates, context, ...proposal } = fixture.response;
    proposal.source_focus = [{ ref: 'A', focus: '出口管制' }, { ref: 'B', focus: '晶片法案' }];
    return { candidates: [{ finishReason: 'STOP', content: { parts: [{ text: JSON.stringify(proposal) }] }}] };
  });
  assert.equal(calls, 1);
  assert.equal(stats.created, 1);
  assert.equal(stats.closed, 1);
  assert.equal(stats.similar, 1);
});
