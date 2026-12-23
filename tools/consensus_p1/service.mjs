// Local statistics sidecar. Only the trusted Relay may connect to this socket.
// Run with its own uid and a private, persistent key directory.
import { createServer } from 'node:net';
import { createServer as httpServer } from 'node:http';
import { topicKey } from './cloud_keys.mjs';
import { readFile, writeFile, unlink, mkdir, lstat } from 'node:fs/promises';
import { join } from 'node:path';
import { randomBytes, createCipheriv, createDecipheriv } from 'node:crypto';
import { open, seal } from '../../ansible_distribution_frontend/src/consensus_crypto.mjs';
import { analyze } from '../consensus_p0/analysis.mjs';
import { publish } from '../consensus_p0/disclosure.mjs';
const { CONSENSUS_SOCKET: socket, CONSENSUS_KEYS: dir } = process.env;
const cloud = !!(process.env.CONSENSUS_BUCKET && process.env.CONSENSUS_KMS);
if (!cloud && (!socket || !dir)) throw Error('configuration required');
if (['DATABASE_URL', 'POSTGRES_PASSWORD', 'CONSENSUS_INDEX_KEY'].some((k) => process.env[k])) {
  throw Error('statistics process must not receive Relay credentials');
}
process.umask(0o077);
if (!cloud) await mkdir(dir, { recursive: true, mode: 0o700 });
async function checkPrivate(path, directory) {
  const info = await lstat(path);
  if (
    info.uid !== process.getuid() ||
    info.mode & 0o077 ||
    !(directory ? info.isDirectory() : info.isFile() && info.nlink === 1)
  ) {
    throw Error('expected private statistics storage');
  }
}
if (!cloud) await checkPrivate(dir, true);
const b64 = (x) => Buffer.from(x).toString('base64');
const bytes = (x) => Buffer.from(x, 'base64');
const id = (x) => typeof x === 'string' && /^[a-f0-9-]{36}$/.test(x);
const cohorts = ['verified_human', 'all_accounts'];
// Remember disjoint cell counts only, never an old answer or voter identifier.
function cells(item) {
  return item.groups.flatMap((g) => ['agree', 'disagree', 'pass', 'missing'].map((k) => g[k]));
}
function historyBox(key, value, decrypt = false) {
  const iv = decrypt ? bytes(value.iv) : randomBytes(12);
  const cipher = (decrypt ? createDecipheriv : createCipheriv)('aes-256-gcm', bytes(key), iv);
  if (decrypt) cipher.setAuthTag(bytes(value.tag));
  const payload = Buffer.concat([
    cipher.update(decrypt ? bytes(value.body) : JSON.stringify(value)),
    cipher.final(),
  ]);
  return decrypt
    ? JSON.parse(payload)
    : { iv: b64(iv), body: b64(payload), tag: b64(cipher.getAuthTag()) };
}
function release(snapshot, m, key) {
  const reports = publish(snapshot, { as_of: m.as_of, algorithm_version: "1.1" });
  const history = m.history ? historyBox(key, m.history, true) : {};
  let pending = false;
  for (const v of snapshot.verified_human.items) {
    const sid = v.statement_id;
    const pair = cohorts.map((c) => reports[c].items.find((i) => i.statement_id === sid));
    if (!pair.some((i) => i.classification)) {
      if (history[sid]?.length) pending = true;
      continue;
    }
    const a = cells(snapshot.all_accounts.items.find((i) => i.statement_id === sid)),
      b = cells(v);
    const vector = [...a, ...b, ...a.map((n, i) => n - b[i])];
    const old = (history[sid] ??= []);
    const population = [
      snapshot.all_accounts.n,
      snapshot.verified_human.n,
      snapshot.all_accounts.n - snapshot.verified_human.n,
    ];
    const totals = (history.counts ??= []);
    const smallChange = totals.some((prev) =>
      prev.some((n, i) => n !== population[i] && Math.abs(n - population[i]) < snapshot.G),
    );
    // Require every changed cell and every observable marginal to move by G.
    for (const group of [a, b, a.map((n, i) => n - b[i])]) {
      for (let j = 0; j < 4; j++) vector.push(group[j] + group[j + 4] + group[j + 8]);
      vector.push(group.reduce((x, y) => x + y, 0));
      for (let j = 0; j < 12; j += 4) vector.push(group[j] + group[j + 1]);
    }
    if (
      smallChange ||
      old.some((prev) =>
        prev.some((n, i) => n !== vector[i] && Math.abs(n - vector[i]) < snapshot.G),
      )
    ) {
      pending = true;
      for (const item of pair)
        Object.assign(item, {
          classification: null,
          agree: null,
          disagree: null,
          pass: null,
          groups: null,
          different: null,
          reason_codes: ['privacy_suppressed'],
        });
    } else {
      if (!old.some((prev) => prev.every((n, i) => n === vector[i]))) old.push(vector);
      if (!totals.some((prev) => prev.every((n, i) => n === population[i])))
        totals.push(population);
      if (pair.every((i) => i.classification)) {
        const denominators = pair.map((i) => i.agree + i.disagree);
        for (const i of pair) if (i.different) i.denominators = denominators;
      }
    }
  }
  for (const report of Object.values(reports)) {
    if (!report.items.some((i) => i.classification)) {
      report.participant_count = null;
      report.status = 'insufficient';
    }
  }
  return { reports, history: historyBox(key, history), pending };
}
async function handle(m) {
  if (!id(m.topic)) throw Error();
  const path = cloud ? null : join(dir, m.topic);
  if (m.op === 'destroy') {
    if (cloud) await topicKey(m.topic,'destroy');
    else await unlink(path).catch((e) => {
      if (e.code !== 'ENOENT') throw e;
    });
    return {};
  }
  if (m.op === 'create') {
    const k = await crypto.subtle.generateKey('X25519', true, ['deriveBits']);
    const data = {
      peer: b64(await crypto.subtle.exportKey('raw', k.publicKey)),
      secret: b64(await crypto.subtle.exportKey('pkcs8', k.privateKey)),
      history: b64(randomBytes(32)),
    };
    if (cloud) await topicKey(m.topic,'create',data);
    else await writeFile(path, JSON.stringify(data), { flag: 'wx', mode: 0o600, flush: true });
    return { peer: data.peer };
  }
  if (!cloud) await checkPrivate(path, false);
  const keys = cloud ? await topicKey(m.topic,"read") : JSON.parse(await readFile(path, 'utf8'));
  if (keys.peer !== m.peer) throw Error();
  const privateKey = await crypto.subtle.importKey('pkcs8', bytes(keys.secret), 'X25519', false, [
    'deriveBits',
  ]);
  const people = [],
    responses = [];
  for (const p of m.people) {
    if (!/^[0-9a-f]{64}$/.test(p.key)) throw Error();
    const answers = {};
    for (const row of p.rows) {
      const { sid, version, box, tier, witnessed } = row;
      if (!id(sid)) throw Error();
      const choice = await open(privateKey, [m.topic, sid, p.key, version, 1].join('/'), box);
      if (m.op === 'mine')
        responses.push({
          statement_id: sid,
          version,
          reconfirm: tier !== 2 && p.tier === 2,
          box: await seal(m.receiver, ['mine', m.topic, sid, m.nonce, version].join('/'), choice),
        });
      answers[sid] = { accepted: true, tier, witnessed: witnessed === true, choice: ['agree', 'disagree', 'pass'][choice] };
    }
    people.push({ key: p.key, eligible: p.eligible, tier: p.tier, witnessed: p.witnessed === true, answers });
  }
  if (m.op === 'mine') return { responses };
  if (m.op === 'validate') return { valid: true };
  const snapshot = analyze({ ...m.policy, people, statements: m.statements });
  if (m.op === 'queue') {
    const pool = snapshot.all_accounts.items
      .filter((i) => !m.answered.includes(i.statement_id))
      .map((i) => ({ id: i.statement_id, e: i.total.e, hash: m.order[i.statement_id] }));
    pool.sort((a, b) => a.e - b.e || a.hash.localeCompare(b.hash));
    const out = [],
      authors = new Set();
    while (out.length < 3 && pool.length) {
      const i = pool.findIndex((s) => !authors.has(m.authors[s.id]));
      const [s] = pool.splice(Math.max(0, i), 1);
      authors.add(m.authors[s.id]);
      out.push(s.id);
      pool.sort((a, b) => a.hash.localeCompare(b.hash));
    }
    return { queue: out };
  }
  if (m.op !== 'publish') throw Error();
  return release(snapshot, m, keys.history);
}
// This endpoint is reachable only through Cloud Run IAM.
const server = cloud ? httpServer(async (req,res)=>{
  res.setHeader('Cache-Control','no-store');
  if(req.method!=='POST'||req.url!=='/stats') return res.writeHead(404).end();
  const chunks=[];
  let size=0;
  try {
    for await(const chunk of req){
      size+=chunk.length;
      if(size>32*1024*1024)return res.writeHead(413).end();
      chunks.push(chunk);
    }
    const m=JSON.parse(Buffer.concat(chunks));
    const result=await handle(m);
    res.writeHead(200,{'Content-Type':'application/json'}).end(JSON.stringify(result));
  } catch {
    res.writeHead(503).end();
  }
}) : createServer((c) => {
  let chunks = [],
    size = 0,
    length = null;
  c.on('error', () => c.destroy());
  c.setTimeout(30000, () => c.destroy());
  c.on('data', (chunk) => {
    chunks.push(chunk);
    size += chunk.length;
    if (size > 192 * 1024 * 1024) return c.destroy();
    if (size < 4) return;
    if (length === null) length = Buffer.concat(chunks, 4).readUInt32BE() + 4;
    if (size < length) return;
    if (size !== length) return c.destroy();
    const buf = Buffer.concat(chunks);
    chunks = [];
    c.setTimeout(0);
    c.pause();
    const send = (x) => {
      const b = Buffer.from(JSON.stringify(x)),
        h = Buffer.alloc(4);
      h.writeUInt32BE(b.length);
      c.end(Buffer.concat([h, b]));
    };
    Promise.resolve()
      .then(() => handle(JSON.parse(buf.subarray(4))))
      .then(send, () => send({ error: 'unavailable' }));
  });
});
server.listen(cloud ? Number(process.env.PORT || 8080) : socket);
for (const signal of ['SIGTERM', 'SIGINT']) process.on(signal, () => server.close());
if (process.argv.includes('--test-parent')) {
  process.stdin.resume();
  process.stdin.on('end', () => server.close());
}
