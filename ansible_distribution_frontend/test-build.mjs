// Exercise the actual production files, including HTTP content negotiation.
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { get } from 'node:http';
import { createHash } from 'node:crypto';
import { readdir, readFile } from 'node:fs/promises';
import { brotliDecompressSync, gunzipSync } from 'node:zlib';
import { createFrontendServer } from './dist/server.mjs';

const server = createFrontendServer({ logger: null }).listen(0, '127.0.0.1');
await once(server, 'listening');

function request(path, encoding = 'identity', method = 'GET') {
  return new Promise((resolve, reject) => {
    get({
      host: '127.0.0.1', port: server.address().port, path, method,
      headers: { 'accept-encoding': encoding },
    }, async response => {
      try {
        const chunks = [];
        for await (const chunk of response) chunks.push(chunk);
        resolve({ status: response.statusCode, headers: response.headers, body: Buffer.concat(chunks) });
      } catch (error) { reject(error); }
    }).on('error', reject);
  });
}

const hash = bytes => createHash('sha256').update(bytes).digest('hex').slice(0, 24);

async function checkAsset(path, isChunk = false) {
  const plain = await request(path);
  assert.equal(plain.status, 200);
  assert.equal(plain.headers['content-encoding'], undefined);
  assert.equal(plain.headers['cache-control'], 'public, max-age=31536000, immutable');
  const br = await request(path, 'gzip, br');
  assert.equal(br.headers.vary, 'Accept-Encoding');
  assert.equal(br.headers['content-encoding'], 'br');
  assert.deepEqual(brotliDecompressSync(br.body), plain.body);
  const gzip = await request(path, 'br;q=0, gzip');
  assert.equal(gzip.headers['content-encoding'], 'gzip');
  assert.deepEqual(gunzipSync(gzip.body), plain.body);
  const head = await request(path, 'br', 'HEAD');
  assert.equal(head.body.length, 0);
  assert.equal(Number(head.headers['content-length']), br.body.length);
  const csp = plain.headers['content-security-policy'];
  const scriptSrc = csp.split(';').map(s => s.trim()).find(s => s.startsWith('script-src '));
  assert.ok(scriptSrc?.split(/\s+/).includes("'self'"));
  assert.ok(!scriptSrc.includes("'unsafe-eval'"));

  if (isChunk) {
    const expected = hash(plain.body);
    assert.ok(path.endsWith('.' + expected + '.mjs'), 'Chunk filename must match its content: ' + path);
    assert.equal(plain.headers['content-type'], 'text/javascript; charset=utf-8');
    assert.deepEqual(plain.body, await readFile(new URL('./dist' + path, import.meta.url)));
    const retry = await request(path + '?retry=abc-1', 'br');
    assert.equal(retry.status, 200);
    assert.equal(retry.headers['content-encoding'], 'br');
    assert.equal(retry.headers['cache-control'], 'public, max-age=31536000, immutable');
    assert.deepEqual(brotliDecompressSync(retry.body), plain.body);
    assert.equal((await request(path + '?v=previous')).headers['cache-control'], 'no-store');
  } else {
    for (const suffix of ['', '?v=previous']) {
      const other = await request(path.split('?')[0] + suffix);
      assert.equal(other.headers['cache-control'], 'no-store');
    }
  }
  return { plain, size: br.body.length };
}

try {
  const health = await request('/health');
  assert.equal(health.status, 200);
  assert.deepEqual(JSON.parse(health.body), { ok: true, service: 'elix-web-frontend' });
  const index = await request('/');
  assert.equal(index.headers['cache-control'], 'no-store');
  assert.equal((await request('/runtime-config.js')).headers['cache-control'], 'no-store');
  const paths = [...index.body.toString().matchAll(/"(\/src\/[\w.]+\?v=[a-f0-9]{24})"/g)].map(m => m[1]);
  assert.deepEqual(paths.map(p => p.split('?')[0]), ['/src/styles.css', '/src/main.mjs']);
  assert.ok(!index.body.toString().includes('/src/chunks/'), 'Lazy chunks must not be preloaded');
  let total = 0;
  for (const path of paths) total += (await checkAsset(path)).size;

  const main = (await request(paths[1])).body.toString();
  const chunks = [...new Set([...main.matchAll(/\/src\/chunks\/[\w.-]+\.mjs/g)].map(m => m[0]))].sort();
  assert.ok(chunks.some(path => path.startsWith('/src/chunks/report-dialog.')), 'Missing lazy report dialog chunk');
  const emitted = (await readdir(new URL('./dist/src/chunks/', import.meta.url)));
  assert.deepEqual(emitted.sort(), chunks.flatMap(path => {
    const name = path.slice('/src/chunks/'.length);
    return [name, name + '.br', name + '.gz'];
  }).sort(), 'Every emitted chunk and compressed variant must be referenced');
  assert.ok(!main.includes('data-report-command'), 'Report dialog must stay out of the initial bundle');
  for (const path of chunks) {
    const { plain, size } = await checkAsset(path, true);
    if (path.startsWith('/src/chunks/report-dialog.')) {
      assert.ok(plain.body.toString().includes('data-report-command'));
    }
    console.log('Lazy chunk', path + ':', size, 'Brotli bytes');
  }
  const missing = await request('/src/chunks/report-dialog.' + '0'.repeat(24) + '.mjs');
  assert.equal(missing.status, 404);
  assert.equal(missing.headers['cache-control'], 'no-store');

  const og = await request('/og/boards/general.png');
  assert.equal(og.status, 200);
  assert.equal(og.headers['content-type'], 'image/png');
  assert.deepEqual([...og.body.subarray(0, 8)], [137, 80, 78, 71, 13, 10, 26, 10]);
  assert.equal(og.body.readUInt32BE(16), 1200);
  assert.equal(og.body.readUInt32BE(20), 630);
  assert.equal((await request('/og-assets/NotoSansTC-Regular.otf')).status, 404);
  const client = await readFile(new URL('./dist/src/main.mjs', import.meta.url), 'utf8');
  assert.doesNotMatch(client, /@resvg|index_bg\.wasm|og_png_worker|NotoSansTC-Regular\.otf/);

  assert.ok(total < 130_000, 'Review bundle growth: ' + total + ' bytes after Brotli');
  console.log('Production JS + CSS:', total, 'Brotli bytes');
} finally {
  server.close();
}
