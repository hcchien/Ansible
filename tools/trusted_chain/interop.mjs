import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
import { exchangeWitness } from '../../ansible_distribution_frontend/src/community_exchange.mjs';
const { url, now, jobs } = JSON.parse(readFileSync(0, 'utf8'));
assert.equal(new URL(url).hostname, '127.0.0.1');
for (const job of jobs) {
  const keys = ['ticket', 'request', 'response'];
  for (const k of keys) job[k] = Buffer.from(job[k], 'base64url');
  let clock = now,
    sent = false;
  const post = async (path, init) => {
    const res = await fetch(url + path, init);
    assert.equal(res.status, 200);
    sent = true;
    if (job.mode === 'expired') clock = job.expires;
    if (job.mode !== 'tamper') return res;
    const bytes = new Uint8Array(await res.arrayBuffer());
    bytes[15] ^= 1;
    return new Response(bytes, { headers: res.headers });
  };
  const run = () => exchangeWitness(job.command, job, post, () => clock);
  if (['write', 'read'].includes(job.mode)) {
    const r = await run();
    assert.ok(r.public && r.phase === 'active' && r.credential?.subject === 'did:example:holder');
  } else await assert.rejects(run, /verification_pending/);
  assert.ok(sent && keys.every((k) => job[k].every((b) => b === 0)));
}
