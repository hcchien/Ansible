import { createRequire } from 'node:module';
import assert from 'node:assert/strict';
import test from 'node:test';
import { draftSchema } from './draft.mjs';
import example from './example.json' with { type: 'json' };

const require = createRequire(import.meta.url);
const ajv = new (require('ajv'))({ strict: true });
const { evidence, response } = example;
const keys = Object.keys(evidence);
const valid = ajv.compile(draftSchema(keys));

test('synthetic response with two bound references', () => {
  assert.ok(valid(response));
  assert.throws(() => draftSchema(['A', 'A']), /insufficient_evidence/);
  const check = ajv.compile(draftSchema(keys, ['issue-1']));
  assert.ok(check({ ...response, duplicate_candidates: ['issue-1'] }));
  assert.ok(!check({ ...response, duplicate_candidates: ['issue-2'] }));
});

for (const patch of [
  { evidence_refs: ['A', 'unknown'] }, { evidence_refs: ['A', 'A'] },
  { seed_statements: ['a', 'b'] }, { seed_statements: ['a', 'b', 'a'] },
  { anchor_text: '  ' }, { title: '字'.repeat(161) }, { duplicate_candidates: ['unknown'] },
  { source_urls: ['https://example.org'] }, { model_version: 'spoof' }, { state: 'published' },
]) {
  test('reject ' + JSON.stringify(patch).slice(0, 55), () => {
    assert.equal(valid({ ...response, ...patch }), false);
  });
}
