import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createServer } from 'node:http';
import { createFrontendServer } from '../server.mjs';
import { renderPageBody } from '../src/forum_page_renderers.mjs';
import { PAGE_IDS } from '../src/state_model.mjs';
import { parseRoute } from '../src/page_routes.mjs';
import { fetchThreadFeed } from '../src/appview_client.mjs';

const route = parseRoute('#/boards/1/threads/t?min_trust_tier=2');
assert.equal(route.pageId, PAGE_IDS.thread);
const board = {
  id: '1',
  legacyHostedBoardId: 'board',
  title: 'Test',
  postingPolicy: { minPostTier: 'verified_human' },
  accessPolicy: { contentVisibility: 'public', readRequirement: 'public' },
};
const posts = [1, 2].map((trustTier) => ({
  trustTier,
  id: 'p' + trustTier,
  authorDid: 'did:elix:a',
  content: 'visible-tier-' + trustTier,
}));
const thread = { authorDid: 'did:elix:a', id: 't', title: 'Original', posts };
for (const sig_verified of [false, undefined, true]) {
  const html = renderPageBody({
    route,
    board,
    thread: { ...thread, sig_verified },
    repliesNextCursor: 23,
    session: { authenticated: true, authRail: 'v3_hosted', trustTier: 'basic_web' },
  });
  assert.equal(html.includes('class="pk-pill"'), false);
  assert.equal(html.includes('內容自發布後未被更改（由 Elix 伺服器驗證）'), sig_verified === true);
  assert.match(html, /visible-tier-2/);
  assert.doesNotMatch(html, /visible-tier-1/);
  assert.match(html, /min_trust_tier=2&amp;cursor=23/);
  assert.doesNotMatch(html, /data-local-draft/);
  assert.match(html, /data-reply-gate="lv2"/);
}
await fetchThreadFeed({
  appViewBaseUrl: 'https://example.test',
  threadId: 't',
  minTrustTier: 2,
  fetchImpl: async (url) => {
    assert.equal(new URL(url).searchParams.get('min_trust_tier'), '2');
    return Response.json({ items: [] });
  },
});
const upstream = createServer((req, res) => {
  const id = req.url.split('/').at(-1);
  res.setHeader('content-type', 'application/json');
  res.end(
    JSON.stringify({
      content: {
        entity_type: 'comment',
        entity_id: id,
        visibility: id === 'hidden' ? 'unlisted' : 'public',
        sig_verified: id !== 'unsigned',
        payload: { body: 'Readable <script>unsafe()</script> & literal $&' },
      },
    }),
  );
});
upstream.listen(0, '127.0.0.1');
await once(upstream, 'listening');
const web = createFrontendServer({
  relayBaseUrl: 'http://127.0.0.1:' + upstream.address().port,
  logger: null,
});
web.listen(0, '127.0.0.1');
await once(web, 'listening');
try {
  const base = 'http://127.0.0.1:' + web.address().port;
  const html = await (await fetch(base + '/content/comment/ok')).text();
  assert.match(html, /data-ssr-preview/);
  assert.match(html, /Readable &lt;script&gt;unsafe/);
  assert.match(html, /property="og:image"/);
  assert.doesNotMatch(html, /<script>unsafe/);
  const image = await fetch(base + '/og/content/comment/ok.png');
  assert.match(image.headers.get('content-type'), /image\/png/);
  const png = Buffer.from(await image.arrayBuffer());
  assert.deepEqual([...png.subarray(0, 8)], [137, 80, 78, 71, 13, 10, 26, 10]);
  assert.equal(png.readUInt32BE(16), 1200);
  assert.equal(png.readUInt32BE(20), 630);
  assert.match(html, /回覆：/);
  for (const id of ['hidden', 'unsigned']) {
    assert.doesNotMatch(
      await (await fetch(base + '/content/comment/' + id)).text(),
      /Readable|data-ssr-preview/,
    );
    assert.equal((await fetch(base + '/og/content/comment/' + id + '.png')).status, 404);
  }
} finally {
  web.close();
  upstream.close();
}
console.log('ok - V3 verified signatures, thread filters, draft entry and public content previews');
