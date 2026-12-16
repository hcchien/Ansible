import { fork, spawn } from 'node:child_process';
import { once } from 'node:events';
import { createInterface } from 'node:readline';
import { createHmac, randomBytes, randomUUID } from 'node:crypto';
import assert from 'node:assert/strict';
import test from 'node:test';
import { chromeProbe } from './browser.mjs';
import { keypair, seal, open } from './web.mjs';
const secret = () => randomBytes(32).toString('hex');
const topic = 'topic',
  sid = 's';
const authKey = secret(),
  indexKey = secret();
const mac = (key, data) => createHmac('sha256', key).update(JSON.stringify(data)).digest('hex');
const participant = (did) => mac(indexKey, ['elix:consensus:participant:v1', topic, did]);
const grant = (id, tier, version, eligible = true) => ({
  id,
  tier,
  eligible,
  version,
  expires: Date.now() + 120000,
});
const authorize = (session, receiver) => {
  assert.ok(session.fresh && session.receiver === receiver);
  const claim = {
    id: participant(session.did),
    topic,
    sid,
    receiver,
    nonce: randomUUID(),
    expires: Date.now() + 30000,
  };
  return { op: 'mine', claim, mac: mac(authKey, claim) };
};

test('Web Crypto + Dart, isolated rewrap, revocation and reconciliation', async (t) => {
  const stats = fork(new URL('./stats.mjs', import.meta.url), [], {
    env: { P0_CONFIG: JSON.stringify({ topic, sid, authKey }) },
    execArgv: [],
  });
  t.after(() => stats.kill());
  async function send(m) {
    assert.doesNotMatch(JSON.stringify(m), /did:|"stance"|"choice"/);
    stats.send(m);
    const [r] = await once(stats, 'message');
    return r.error ?? r.result;
  }
  const app = spawn(process.env.DART ?? 'dart', ['tool/consensus_p0.dart'], {
    cwd: new URL('../../ansible_node/app/', import.meta.url),
    stdio: ['pipe', 'pipe', 'inherit'],
  });
  t.after(() => app.kill());
  const lines = createInterface({ input: app.stdout })[Symbol.asyncIterator]();
  async function dart(data) {
    app.stdin.write(JSON.stringify(data) + '\n');
    return JSON.parse((await lines.next()).value);
  }
  const webDid = 'did:elix:example1',
    appDid = 'did:elix:example2';
  const w = participant(webDid),
    a = participant(appDid);
  const audit = (...grants) => send({ op: 'audit', grants });
  assert.equal(await send({ op: 'probe' }), 'analysis_key_unavailable');
  const { peer, key_id } = await send({ op: 'rotate' });
  const write = (id, box) => send({ op: 'put', id, version: 1, key_id, box });
  const scope = (id) => [topic, sid, id, 1, key_id].join('/');
  const chrome = process.env.P0_CHROME ? await chromeProbe(t) : null;
  const web = chrome ? await chrome.seal(peer, scope(w)) : await seal(peer, scope(w), 0);
  const mobile = await dart({ peer, scope: scope(a) });
  assert.equal(web.ciphertext.length, mobile.box.ciphertext.length);
  assert.equal(await write(w, web), 'qualification_pending');
  await audit(grant(w, 2, 1), grant(a, 2, 1));
  assert.equal(await write(a, web), 'invalid_request');
  assert.equal(await write(w, { ...web, extra: 'plaintext' }), 'invalid_request');
  assert.deepEqual(await write(w, web), { version: 1 });
  assert.deepEqual(await write(a, mobile.box), { version: 1 });
  assert.equal(await write(w, web), 'stale_vote_intent');
  const probe = () => send({ op: 'probe' });
  assert.deepEqual(await probe(), { all: 2, strong: 2 });
  const next = await send({ op: 'rotate' });
  assert.notEqual(peer, next.peer);
  assert.equal(await write(w, web), 'analysis_key_unavailable');
  const receiver = chrome ?? (await keypair());
  assert.throws(() => authorize({ fresh: false }, receiver.publicKey));
  const request = authorize(
    { did: webDid, fresh: true, receiver: receiver.publicKey },
    receiver.publicKey,
  );
  for (const change of [{ id: a }, { receiver: mobile.receiver }]) {
    assert.equal(
      await send({ ...request, claim: { ...request.claim, ...change } }),
      'unauthorized',
    );
  }
  const response = await send(request);
  if (chrome)
    assert.ok(await chrome.verify('mine/topic/s/' + request.claim.nonce + '/1', response));
  else
    assert.equal(
      await open(receiver.privateKey, 'mine/topic/s/' + request.claim.nonce + '/1', response),
      0,
    );
  assert.equal(await send(request), 'unauthorized');
  const other = authorize({ did: appDid, fresh: true, receiver: mobile.receiver }, mobile.receiver);
  assert.equal(
    await dart({ scope: 'mine/topic/s/' + other.claim.nonce + '/1', box: await send(other) }),
    true,
  );
  await send({ op: 'event', grant: grant(w, 0, 2) });
  await send({ op: 'event', grant: grant(w, 2, 1) });
  assert.deepEqual(await probe(), { all: 2, strong: 1 });
  assert.equal(await audit(grant(w, 0, 2)), 'qualification_pending');
  assert.equal(await probe(), 'qualification_pending');
  assert.equal(await write(a, mobile.box), 'qualification_pending');
  // Simulate a missed suspension event. Next scheduled full sweep repairs it.
  assert.equal(await audit(grant(w, 0, 2), grant(a, 0, 2, false)), true);
  assert.deepEqual(await probe(), { all: 1, strong: 0 });
  await send({ op: 'event', grant: { ...grant(w, 0, 3), expires: 0 } });
  assert.equal(await probe(), 'qualification_pending');
  assert.equal(await send({ op: 'destroy' }), true);
  for (const m of [other, { op: 'rotate' }, { op: 'probe' }])
    assert.equal(await send(m), 'analysis_key_unavailable');
});
