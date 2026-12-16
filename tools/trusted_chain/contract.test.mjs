import test from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import * as contract from './contract.mjs';
const Ajv = createRequire(import.meta.url)('ajv');
const ajv = new Ajv({ strict: true });
const validate = Object.fromEntries(
  Object.entries(contract).map(([key, schema]) => [key, ajv.compile(schema)]),
);
const id = 'a'.repeat(43),
  signature = 'a'.repeat(86),
  subject = 'did:example:h';
test('private schemas exclude supplied identity, witnesses and tier', () => {
  const cmd = {
    action: 'confirm',
    at: 1,
    version: 2,
    intent_id: id,
    target: id,
    code: '004565',
    accept: false,
    signature,
  };
  const vc = {
    type: 'CommunityAttestationCredential',
    issuer: 'did:example:isolated-issuer',
    subject,
    valid_from: 1,
    valid_until: 15552001,
    status: id,
    proof: signature,
  };
  const body = { version: 2, progress: 2, used: 0, public: false, credential: vc };
  assert.ok(validate.command(cmd) && validate.response(body));
  assert.ok(!validate.command({ ...cmd, signature: id }));
  assert.ok(!validate.command({ action: 'me', target: id }));
  for (const field of ['device', 'witness', 'passport', 'trust_tier', 'root', 'pair']) {
    assert.ok(!validate.command({ ...cmd, [field]: id }));
    assert.ok(!validate.response({ ...body, credential: { ...vc, [field]: id } }));
    assert.ok(!validate.badge({ community_verified: true, [field]: id }));
  }
});
test('status and public projection are closed', () => {
  const s = ['elix:cv:status:v1', subject, id, 1, true, 15];
  assert.ok(validate.status(s) && !validate.status([...s, id]));
  assert.ok(
    validate.badge({}) &&
      validate.badge({ community_verified: true }) &&
      !validate.badge({ community_verified: false }),
  );
});
