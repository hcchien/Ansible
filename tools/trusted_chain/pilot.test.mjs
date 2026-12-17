import test from 'node:test';
import assert from 'node:assert/strict';
import { blank, review } from './pilot.mjs';
import { verifyCommunityCredential } from '../../ansible_distribution_frontend/src/community_account.mjs';

test('TC09 separates untested platforms, missing samples and incidents', () => {
  const data = blank();
  for (const gate in data.ios.checks) data.ios.checks[gate] = 'passed';
  assert.equal(review(data).ios.decision, '待收案');
  assert.equal(review(data).android.decision, '不得招募');
  assert.equal(review(data).ios.rates.recovered, null);
  data.ios.counts.completedWithin24h = { numerator: 3, denominator: 4 };
  data.ios.counts.understood = { numerator: 1, denominator: 2 };
  assert.equal(review(data).ios.rates.completedWithin24h, 0.75);
  data.android.incident = true;
  assert.equal(review(data).ios.decision, '立即停發並隱藏');
  assert.throws(() => review({ ...data, did: 'private' }));
  data.ios.counts.recovered.numerator = 1;
  assert.throws(() => review(data));
});

test('private credential requires the correct issuer, holder, proof, validity and minimal fields', async () => {
  const pair = await crypto.subtle.generateKey('Ed25519', false, ['sign', 'verify']);
  const verifyKey = new Uint8Array(await crypto.subtle.exportKey('raw', pair.publicKey));
  const session = { did: 'did:example:h', issuer: 'did:example:i', verifyKey };
  const vc = {
    type: 'CommunityAttestationCredential',
    issuer: session.issuer,
    subject: session.did,
    valid_from: 1,
    valid_until: 15552001,
    status: 'a'.repeat(43),
  };
  vc.proof = Buffer.from(
    await crypto.subtle.sign(
      'Ed25519',
      pair.privateKey,
      new TextEncoder().encode(JSON.stringify(vc)),
    ),
  ).toString('base64url');
  const state = { phase: 'active', until: vc.valid_until, credential: vc };
  assert.ok(await verifyCommunityCredential(state, session, 2));
  assert.ok(!(await verifyCommunityCredential(state, session, state.until)));
  for (const patch of [
    { subject: 'other' },
    { issuer: 'other' },
    { proof: 'A'.repeat(86) },
    { witness: 'private' },
    { status: 'b'.repeat(43) },
  ]) {
    assert.ok(
      !(await verifyCommunityCredential({ ...state, credential: { ...vc, ...patch } }, session, 2)),
    );
  }
});
