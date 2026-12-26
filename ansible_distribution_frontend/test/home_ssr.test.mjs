import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createServer } from 'node:http';
import { createFrontendServer } from '../server.mjs';

const item = {
  entity_type: 'thread', entity_id: 't', author_did: 'did:elix:test', board_id: '1',
  visibility: 'public', sig_verified: true, payload: { title: 'Sample title', body: '</script> & <b>text</b>' },
};
const calls = [];
let reply = (res) => res.end(JSON.stringify({ items: [item], has_more: true, next_cursor: 3 }));
const backend = createServer((req, res) => {
  calls.push(req);
  res.setHeader('content-type', 'application/json');
  reply(res);
}).listen(0, '127.0.0.1');
await once(backend, 'listening');
const web = createFrontendServer({
  appViewBaseUrl: 'http://127.0.0.1:' + backend.address().port, logger: null,
}).listen(0, '127.0.0.1');
await once(web, 'listening');
const origin = 'http://127.0.0.1:' + web.address().port;
const read = (path = '/', headers = {}) => fetch(origin + path, {
  headers: { accept: 'text/html', 'accept-encoding': 'gzip', ...headers },
});

try {
  const response = await read('/?lang=en', { cookie: 'pref=light' });
  const html = await response.text();
  assert.equal(response.headers.get('cache-control'), 'private, no-store');
  assert.equal(response.headers.get('content-encoding'), 'gzip');
  assert.match(html, /<html lang="en"/);
  assert.match(html.split('<script type="application\/json"')[0], /data-home-preview[\s\S]*Sample title/);
  assert.doesNotMatch(html, /<b>text<\/b>/);
  const data = JSON.parse(html.match(/id="elix-home-data">([\s\S]*?)<\/script>/)[1]);
  assert.deepEqual(data, { items: [item], next_cursor: 3, has_more: true });
  assert.equal(calls.length, 1);
  assert.equal(calls[0].url, '/api/v1/explore?limit=10&include_engagement=false&scope=boards');
  assert.equal(calls[0].headers.cookie, undefined);
  assert.equal(calls[0].headers.authorization, undefined);
  for (const headers of [
    { cookie: 'elix_session=example' }, { cookie: 'pref=a; trisaura_session=example' },
    { authorization: 'Bearer example' },
  ]) {
    assert.doesNotMatch(await (await read('/', headers)).text(), /elix-home-data|Sample title/);
  }
  await (await read('/?cursor=12')).text();
  assert.equal(calls.length, 1);

  for (const patch of [{ entity_type: 'murmur' }, { board_id: null }, { deleted: true }, { removed: true }, { sig_verified: false },
    { visibility: 'unlisted' }, { visibility: 'private' }]) {
    reply = res => res.end(JSON.stringify({ items: [{ ...item, ...patch }] }));
    assert.doesNotMatch(await (await read()).text(), /Sample title|elix-home-data/);
  }
  for (const failure of [
    res => res.writeHead(503).end(), res => res.end('invalid'),
    res => res.end('x'.repeat(524289)),
  ]) {
    reply = failure;
    const fallback = await (await read()).text();
    assert.match(fallback, /Loading/);
    assert.match(fallback, /src\/main.mjs/);
    assert.doesNotMatch(fallback, /elix-home-data/);
  }
  reply = res => res.writeHead(504).end();
  assert.match(await (await read()).text(), /elix-home-data.*"unavailable":true/);
  const before = calls.length;
  reply = res => setTimeout(() => res.end(JSON.stringify({items: [item], has_more: true, next_cursor: 9})), 550);
  const late = await (await read()).text();
  assert.match(late, /Loading/);
  assert.doesNotMatch(late, /data-home-preview/);
  assert.match(late, /elix-home-data.*"next_cursor":9/);
  reply = () => {};
  const timeout = await (await read()).text();
  assert.match(timeout, /elix-home-data.*"unavailable":true/);
  assert.equal(calls.length, before + 2);
  console.log('ok - SSR uses public verified content only and falls back on slow or invalid responses');
} finally {
  web.close();
  backend.close();
  backend.closeAllConnections();
}
