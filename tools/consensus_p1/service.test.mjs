import test from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { chmod, mkdtemp, rm, stat } from 'node:fs/promises';
import { randomUUID } from 'node:crypto';
import { createConnection } from 'node:net';
import { setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';
import { seal } from '../../ansible_distribution_frontend/src/consensus_crypto.mjs';

test(
  'isolated statistics service retains topic keys across restart and honors erasure',
  { timeout: 15000 },
  async () => {
    const dir = await mkdtemp('/tmp/elix-stat-');
    const socket = dir + '/stats.sock';
    const keys = dir + '/keys';
    const topic = randomUUID();
    const env = { CONSENSUS_KEYS: keys, CONSENSUS_SOCKET: socket };
    let child;
    function start(extra = {}) {
      child = spawn(process.execPath, [fileURLToPath(new URL('./service.mjs', import.meta.url))], {
        env: { ...env, ...extra },
        stdio: 'ignore',
      });
      return once(child, 'exit');
    }
    async function ready() {
      for (let i = 0; i < 150; i++) {
        if (await stat(socket).catch(() => null)) return;
        await delay(20);
      }
      assert.fail('socket unavailable');
    }
    async function request(op, peer, data = {}) {
      const conn = createConnection(socket);
      conn.setTimeout(3000, () => conn.destroy(Error('timeout')));
      const json = Buffer.from(JSON.stringify({ topic, op, peer, people: [], ...data }));
      const size = Buffer.alloc(4);
      size.writeUInt32BE(json.length);
      conn.write(Buffer.concat([size, json]));
      const chunks = [];
      for await (const data of conn) chunks.push(data);
      const reply = Buffer.concat(chunks);
      assert.equal(reply.readUInt32BE(), reply.length - 4);
      return JSON.parse(reply.subarray(4));
    }
    try {
      assert.equal((await start({ CONSENSUS_INDEX_KEY: 'synthetic' }))[0], 1);
      const exit = start();
      await ready();
      const created = await request('create');
      assert.deepEqual(Object.keys(created), ['peer']);
      assert.equal((await stat(keys)).mode & 0o777, 0o700);
      assert.equal((await stat(keys + '/' + topic)).mode & 0o777, 0o600);
      child.kill();
      await exit;
      const restarted = start();
      await ready();
      assert.deepEqual(await request('validate', created.peer), { valid: true });
      const anchor = randomUUID();
      const ordinary = randomUUID();
      const statements = [
        { id: anchor, kind: 'anchor', accepted: true },
        { id: ordinary, kind: 'ordinary', accepted: true },
      ];
      const people = await Promise.all(Array.from({length:120}, async (_, i) => {
        const key = i.toString(16).padStart(64, '0');
        const tier = i < 40 ? 2 : 1;
        const witnessed = i >= 40 && i < 80;
        const rows = await Promise.all([anchor, ordinary].map(async sid => ({
          sid, tier, witnessed, version:1,
          box: await seal(created.peer, [topic, sid, key, 1, 1].join('/'),
            sid === anchor ? i % 2 : Math.floor((i % 4) / 2)),
        })));
        return {key, tier, eligible:true, witnessed, rows};
      }));
      // The first ordinary question prioritizes coverage, then the per-participant
      // stable pseudo-random order and different authors. No client shuffling,
      // prior answer replay, anchor in the ordinary queue, or stance-based routing.
      const [a,b,c,d] = Array.from({length:4}, () => randomUUID());
      const extra = [a,b,c,d].map(id => ({id, kind:'ordinary', accepted:true}));
      const assignment = await request('queue', created.peer, {
        statements:[...statements,...extra], people, answered:[d],
        order:{[ordinary]:'0',[a]:'1',[b]:'2',[c]:'3',[d]:'4',[anchor]:'0'},
        authors:{[a]:'one',[b]:'one',[c]:'three',[ordinary]:'two',[d]:'four'},
      });
      assert.deepEqual(assignment.queue, [a,ordinary,c]);
      const another = await request('queue', created.peer, {
        statements:[...statements,...extra], people, answered:[d],
        order:{[ordinary]:'0',[a]:'2',[b]:'3',[c]:'1',[d]:'4',[anchor]:'0'},
        authors:{[a]:'one',[b]:'one',[c]:'three',[ordinary]:'two',[d]:'four'},
      });
      assert.deepEqual(another.queue,[c,ordinary,a]);
      const as_of = '2026-12-17T00:00:00Z';
      const initial = await request('publish', created.peer, {statements, people, as_of});
      assert.equal(initial.reports.all_accounts.participant_count, 120);
      assert.equal(initial.reports.verified_human.participant_count, 80);
      assert.equal(initial.reports.verified_human.algorithm_version, '1.1');
      assert.doesNotMatch(JSON.stringify(initial.reports), /witnessed|participant_key/);
      // Revoking witnesses changes only high trust. Retain disclosure history.
      for (const p of people) p.witnessed = false;
      const revoked = await request('publish', created.peer,
        {statements, people, as_of, history:initial.history});
      assert.equal(revoked.reports.all_accounts.participant_count, 120);
      assert.equal(revoked.reports.verified_human.participant_count, 40);
      await chmod(keys + '/' + topic, 0o644);
      assert.deepEqual(await request('validate', created.peer), { error: 'unavailable' });
      await chmod(keys + '/' + topic, 0o600);
      await request('destroy');
      assert.deepEqual(await request('validate', created.peer), { error: 'unavailable' });
      child.kill();
      await restarted;
      await chmod(keys, 0o755);
      assert.equal((await start())[0], 1);
    } finally {
      if (child?.exitCode === null && !child.signalCode) child.kill();
      await rm(dir, { recursive: true, force: true });
    }
  },
);
