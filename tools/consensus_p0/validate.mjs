import { createRequire } from 'node:module';
import assert from 'node:assert/strict';
import { schemas } from './contract.mjs';
import mock from './mock.json' with { type: 'json' };
import { analyze } from './analysis.mjs';
import { publish } from './disclosure.mjs';
import { fixture, cases } from './fixtures.mjs';
import { mock as generated } from './demo.mjs';
assert.deepEqual(generated, mock);
const require = createRequire(import.meta.url);
const ajv = new (require('ajv'))({ strict: true });
require('ajv-formats')(ajv);
const v = Object.fromEntries(
  Object.entries(schemas).map(([name, schema]) => [name, ajv.compile(schema)]),
);
for (const [name, data] of Object.entries({
  Create: mock.create,
  Topic: mock.topic,
  Legacy: mock.legacy,
  Error: mock.conflict,
})) {
  assert.ok(v[name](data), JSON.stringify(v[name].errors));
}
assert.ok(v.Error(mock.plaintext));
for (const r of Object.values(mock.reports))
  assert.ok(v.Report(r), JSON.stringify(v.Report.errors));
for (const c of cases)
  for (const r of Object.values(
    publish(analyze(fixture(c)), { as_of: mock.reports.ready.as_of }),
  )) {
    assert.ok(v.Report(r), JSON.stringify(v.Report.errors));
  }
const vote = {
  mode: 'consensus_v1',
  intent_id: 'i',
  consent: true,
  supersedes: 0,
  key_id: 1,
  box: {
    epk: 'A'.repeat(43) + '=',
    iv: 'A'.repeat(16),
    ciphertext: 'A'.repeat(23) + '=',
  },
};
assert.ok(v.Vote(vote));
assert.ok(!v.Vote({ ...vote, consent: false }));
assert.ok(!v.Vote({ ...vote, stance: 'agree' }));
assert.ok(!v.Vote({ ...vote, box: undefined }));
assert.ok(!v.Export({ kind: 'pseudonymous_matrix', cohort: 'all_accounts', intent_id: 'i' }));
assert.ok(!v.Report({ ...mock.reports.ready, status: 'unavailable' }));
assert.ok(
  !v.Report({
    ...mock.reports.insufficient,
    items: [{ ...mock.reports.insufficient.items[0], agree: 0 }],
  }),
);
assert.ok(!v.Create({ ...mock.create, seed_statements: ['one'] }));
const source = 'https://example.org/article';
const ref = {url:source,title:'Article',publisher:'News',viewpoint:'Focus on costs'};
assert.ok(v.Create({...mock.create,source_urls:[source],source_references:[ref]}));
assert.ok(v.Topic({...mock.topic,source_urls:[source],source_references:[ref]}));
assert.ok(!v.Create({...mock.create,source_urls:[source],source_references:[{...ref,viewpoint:'x'.repeat(1001)}]}));
assert.ok(!v.Topic({...mock.topic,source_references:[{...ref,did:'private'}]}));
const link = {board_id:'board-b',thread_id:'thread-a'};
assert.ok(v.Create({...mock.create,source_thread_id:'thread-a'}));
assert.ok(v.Topic({...mock.topic,board_title:'Board B',scope:'board',related_threads:[link]}));
assert.ok(v.RelatedThread(link));
assert.ok(v.RelationResult({related_threads:[link]}));
assert.ok(!v.RelatedThread({...link,acl:'public'}));
assert.ok(!v.Topic({...mock.topic,related_threads:[{...link,did:'private'}]}));
console.log('Validated', Object.keys(v).length, 'schemas, mock responses and rejection cases');
