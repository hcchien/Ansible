import test from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { chmod, mkdtemp, rm, stat } from 'node:fs/promises';
import { randomUUID } from 'node:crypto';
import { createConnection } from 'node:net';
import { setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';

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
    async function request(op, peer) {
      const conn = createConnection(socket);
      conn.setTimeout(3000, () => conn.destroy(Error('timeout')));
      const json = Buffer.from(JSON.stringify({ topic, op, peer, people: [] }));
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
