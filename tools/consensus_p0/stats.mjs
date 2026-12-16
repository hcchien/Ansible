// Single topic + statement process. Private keys never cross IPC.
// Parent simulates the trusted qualification channel and untrusted request transport.
import { createHmac, timingSafeEqual } from 'node:crypto';
import { keypair, seal, open } from './web.mjs';
const { authKey, topic, sid } = JSON.parse(process.env.P0_CONFIG);
const votes = new Map(),
  grants = new Map(),
  spent = new Set();
let key,
  epoch = 0,
  syncedUntil = 0,
  destroyed = false;
function check(ok, code = 'invalid_request') {
  if (!ok) throw Error(code);
}
const scope = (id, version, epoch) => [topic, sid, id, version, epoch].join('/');
const signed = (data, signature) => {
  const expected = createHmac('sha256', authKey).update(JSON.stringify(data)).digest();
  check(timingSafeEqual(expected, Buffer.from(signature, 'hex')), 'unauthorized');
};
function qualify(grant) {
  check(Object.keys(grant).sort().join(',') === 'eligible,expires,id,tier,version');
  const { id, tier, eligible, version, expires } = grant;
  check(
    /^[a-f0-9]{64}$/.test(id) &&
      [0, 1, 2].includes(tier) &&
      typeof eligible === 'boolean' &&
      Number.isSafeInteger(version) &&
      Number.isSafeInteger(expires),
  );
  if ((grants.get(id)?.version ?? -1) < version)
    grants.set(id, { tier, eligible, version, expires });
}
async function handle(m) {
  const now = Date.now();
  check(!destroyed, 'analysis_key_unavailable');
  if (m.op === 'destroy') {
    key = null;
    votes.clear();
    grants.clear();
    spent.clear();
    destroyed = true;
    return true;
  }
  if (m.op === 'rotate') {
    const next = await keypair();
    const staged = new Map();
    for (const [id, row] of votes) {
      const choice = await open(key.privateKey, scope(id, row.version, epoch), row.box);
      staged.set(id, {
        ...row,
        box: await seal(next.publicKey, scope(id, row.version, epoch + 1), choice),
      });
    }
    for (const [id, row] of staged) votes.set(id, row);
    key = next;
    epoch++;
    return { key_id: epoch, peer: key.publicKey };
  }
  if (m.op === 'event') {
    qualify(m.grant);
    return true;
  }
  if (m.op === 'audit') {
    syncedUntil = 0;
    check(Array.isArray(m.grants), 'qualification_pending');
    const keys = new Set(m.grants.map((g) => g.id));
    check(keys.size === m.grants.length, 'qualification_pending');
    for (const id of votes.keys()) check(keys.has(id), 'qualification_pending');
    for (const g of m.grants) {
      check(g.version >= (grants.get(g.id)?.version ?? 0), 'qualification_pending');
      qualify(g);
    }
    // Forget stale cached qualifications, including keys without any votes.
    for (const id of grants.keys()) if (!keys.has(id)) grants.delete(id);
    syncedUntil = now + 60000;
    return true;
  }
  check(key, 'analysis_key_unavailable');
  if (m.op === 'mine') {
    signed(m.claim, m.mac);
    const { id, receiver, nonce, expires } = m.claim;
    check(
      m.claim.topic === topic &&
        m.claim.sid === sid &&
        expires > now &&
        !spent.has(nonce) &&
        votes.has(id),
      'unauthorized',
    );
    spent.add(nonce);
    const row = votes.get(id);
    const choice = await open(key.privateKey, scope(id, row.version, epoch), row.box);
    return seal(receiver, ['mine', topic, sid, nonce, row.version].join('/'), choice);
  }
  check(now < syncedUntil, 'qualification_pending');
  for (const id of votes.keys()) check(grants.get(id)?.expires > now, 'qualification_pending');
  if (m.op === 'put') {
    check(Object.keys(m).sort().join(',') === 'box,id,key_id,op,version');
    const { id, box, key_id, version } = m;
    const g = grants.get(id);
    check(g?.eligible && g.expires > now, 'board_restricted');
    check(epoch === key_id, 'analysis_key_unavailable');
    check(version === (votes.get(id)?.version ?? 0) + 1, 'stale_vote_intent');
    check(Object.keys(box).sort().join(',') === 'ciphertext,epk,iv');
    await open(key.privateKey, scope(id, version, epoch), box);
    votes.set(id, { version, box, tier: g.tier });
    return { version };
  }
  check(m.op === 'probe');
  // Test-only aggregate membership assertion. No per-user or choice output.
  let all = 0,
    strong = 0;
  for (const [id, row] of votes) {
    const g = grants.get(id);
    if (!g.eligible) continue;
    await open(key.privateKey, scope(id, row.version, epoch), row.box);
    all++;
    if (g.tier === 2 && row.tier === 2) strong++;
  }
  return { all, strong };
}
const codes = [
  'analysis_key_unavailable',
  'qualification_pending',
  'board_restricted',
  'stale_vote_intent',
  'unauthorized',
];
let queue = Promise.resolve();
process.on('message', (m) => {
  queue = queue
    .then(() => handle(m))
    .then(
      (result) => process.send({ result }),
      (e) => process.send({ error: codes.includes(e.message) ? e.message : 'invalid_request' }),
    );
});
