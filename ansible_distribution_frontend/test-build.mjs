// Exercise the actual production files, including HTTP content negotiation.
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { get } from 'node:http';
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

try {
  const health = await request('/health');
  assert.equal(health.status, 200);
  assert.deepEqual(JSON.parse(health.body), { ok: true, service: 'elix-web-frontend' });
  const index = await request('/');
  assert.equal(index.headers['cache-control'], 'no-store');
  assert.equal((await request('/runtime-config.js')).headers['cache-control'], 'no-store');
  const paths = [...index.body.toString().matchAll(/"(\/src\/[\w.]+\?v=[a-f0-9]{24})"/g)].map(m => m[1]);
  assert.deepEqual(paths.map(p => p.split('?')[0]), ['/src/styles.css', '/src/main.mjs']);
  let total = 0;
  for (const path of paths) {
    const plain = await request(path);
    assert.equal(plain.status, 200);
    assert.equal(plain.headers['content-encoding'], undefined);
    assert.equal(plain.headers['cache-control'], 'public, max-age=31536000, immutable');
    const br = await request(path, 'gzip, br');
    assert.equal(br.headers.vary, 'Accept-Encoding');
    assert.equal(br.headers['content-encoding'], 'br');
    assert.deepEqual(brotliDecompressSync(br.body), plain.body);
    total += br.body.length;
    const gzip = await request(path, 'br;q=0, gzip');
    assert.equal(gzip.headers['content-encoding'], 'gzip');
    assert.deepEqual(gunzipSync(gzip.body), plain.body);
    const head = await request(path, 'br', 'HEAD');
    assert.equal(head.body.length, 0);
    assert.equal(Number(head.headers['content-length']), br.body.length);
    for (const suffix of ['', '?v=previous']) {
      const other = await request(path.split('?')[0] + suffix);
      assert.equal(other.headers['cache-control'], 'no-store');
    }
  }
  assert.ok(total < 130_000, 'Review bundle growth: ' + total + ' bytes after Brotli');
  console.log('Production JS + CSS:', total, 'Brotli bytes');
} finally {
  server.close();
}
