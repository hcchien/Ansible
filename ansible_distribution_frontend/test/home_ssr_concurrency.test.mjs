import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createServer } from 'node:http';
import { createFrontendServer } from '../server.mjs';

const upstream = [];
const core = createServer((req, res) => upstream.push({ req, res }))
  .listen(0, '127.0.0.1');
await once(core, 'listening');
const web = createFrontendServer({
  appViewBaseUrl: 'http://127.0.0.1:' + core.address().port, logger: null,
}).listen(0, '127.0.0.1');
await once(web, 'listening');
const url = 'http://127.0.0.1:' + web.address().port;
const read = (params = '', signal, headers = {}) => fetch(url + '/' + params, {
  headers: { accept: 'text/html', 'accept-encoding': 'identity', ...headers }, signal,
});
const page = title => ({ items: [{
  entity_type: 'thread', board_id: 'general', entity_id: 't', author_did: 'did:elix:fixture',
  visibility: 'public', sig_verified: true, payload: { title },
}] });
const waitFor = async predicate => {
  for (let i = 0; i < 100 && !predicate(); i++) {
    await new Promise(resolve => setTimeout(resolve, 5));
  }
  assert.ok(predicate(), 'expected upstream state');
};

try {
  const disconnect = new AbortController();
  const first = await read('?lang=en', disconnect.signal);
  const other = await read('?lang=zh-Hant');
  await waitFor(() => upstream.length === 1);
  const signedIn = await read('', undefined, { cookie: 'elix_session=fixture' });
  assert.doesNotMatch(await signedIn.text(), /elix-home-data/);

  disconnect.abort();
  await first.body.cancel().catch(() => {});
  assert.equal(upstream.length, 1);
  assert.equal(upstream[0].req.headers.cookie, undefined);
  upstream[0].res.end(JSON.stringify(page('First snapshot')));
  const shared = await other.text();
  assert.match(shared, /<html lang="zh-Hant"/);
  assert.match(shared, /First snapshot/);

  const fresh = await read();
  await waitFor(() => upstream.length === 2);
  upstream[1].res.end(JSON.stringify(page('Updated snapshot')));
  const freshHtml = await fresh.text();
  assert.match(freshHtml, /Updated snapshot/);
  assert.doesNotMatch(freshHtml, /First snapshot/);

  const last = new AbortController();
  const abandoned = await read('', last.signal);
  await waitFor(() => upstream.length === 3);
  const closed = once(upstream[2].res, 'close');
  last.abort();
  await abandoned.body.cancel().catch(() => {});
  await closed;

  const next = await read();
  await waitFor(() => upstream.length === 4);
  upstream[3].res.end(JSON.stringify(page('After disconnect')));
  assert.match(await next.text(), /After disconnect/);
  console.log('ok - shared anonymous SSR, fresh subsequent reads and independent cancellation');
} finally {
  web.closeAllConnections();
  core.closeAllConnections();
  web.close();
  core.close();
}
