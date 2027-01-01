import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { once } from 'node:events';

process.env.ELIX_DISCUSSION_PILOTS = 'true';
delete process.env.PUBLIC_BASE_URL;
delete process.env.OG_DEFAULT_IMAGE;

const { createFrontendServer } = await import('../server.mjs');
const { renderDynamicOgSvg, buildDeliberationCard, buildOgImageAlt } = await import('../src/og_image.mjs');
const { createOgPngCache, renderOgPng, OgRenderBusyError, ogImageVersion } = await import('../src/og_png.mjs');
const { renderMetaTags } = await import('../src/og_meta.mjs');

function assertPng(body) {
  assert.deepEqual([...body.subarray(0, 8)], [137, 80, 78, 71, 13, 10, 26, 10]);
  assert.equal(body.toString('ascii', 12, 16), 'IHDR');
  assert.equal(body.readUInt32BE(16), 1200);
  assert.equal(body.readUInt32BE(20), 630);
}

function meta(html, name) {
  for (const tag of html.match(/<meta\b[^>]*>/g) ?? []) {
    if (tag.includes('property="' + name + '"') || tag.includes('name="' + name + '"')) {
      return /content="([^"]*)"/.exec(tag)?.[1].replaceAll('&amp;', '&');
    }
  }
  return undefined;
}

const id = '00000000-0000-4000-8000-000000000001';
let boardTitle = '公共討論';
let contentVisible = true;
let topicStatus = 200;
let topicRequests = 0;
const topic = {
  board: 'elix:public', id, status: 'collecting', title: '公民參與 <討論>',
  prompt: '我們如何一起參與公共討論？', source_urls: [], statements: [],
  report: { cohort: 'verified_human', status: 'insufficient', items: [], reason_codes: [] },
  reports: {
    all_accounts: {
      status: 'ready', cohort: 'all_accounts', participant_count: 42, threshold: 25,
      mode: 'consensus_v1', algorithm_version: '1.1', as_of: '2027-01-01T00:00:00Z',
      reason_codes: [], items: [{ statement_id: 's1', classification: 'common', different: false,
        reason_codes: [], agree_ratio: 0.6, disagree_ratio: 0.4 }],
    },
    verified_human: { status: 'below_threshold', participant_count: 7, threshold: 20 },
  },
};

const relay = createServer((req, res) => {
  res.setHeader('content-type', 'application/json');
  if (req.url === '/api/v1/forum-host/boards') {
    res.end(JSON.stringify({ boards: [{ hosted_board_id: 'general', slug: 'general', title: boardTitle, description: '閱讀與交流 <觀點>' }] }));
  } else if (req.url === '/api/v1/forum-host/threads/t1/preview') {
    res.end(JSON.stringify({ title: '討論串標題', excerpt: '討論串摘要' }));
  } else if (req.url === '/api/v3/content/comment/c1') {
    res.end(JSON.stringify({ content: {
      entity_type: 'comment', entity_id: 'c1', visibility: contentVisible ? 'public' : 'private',
      sig_verified: true, payload: { body: '匿名回覆的內容' },
    } }));
  } else if (req.url === '/api/v3/public-deliberations/' + id ||
             req.url === '/api/v3/boards/general/deliberations/' + id) {
    topicRequests++;
    res.statusCode = topicStatus;
    const board = req.url.startsWith('/api/v3/boards/') ? 'general' : 'elix:public';
    res.end(JSON.stringify({ ...topic, board, board_title: '公共討論' }));
  } else {
    res.statusCode = 404;
    res.end('{}');
  }
});
relay.listen(0, '127.0.0.1');
await once(relay, 'listening');
const web = createFrontendServer({ relayBaseUrl: 'http://127.0.0.1:' + relay.address().port, logger: null });
web.listen(0, '127.0.0.1');
await once(web, 'listening');
const base = 'http://127.0.0.1:' + web.address().port;

async function getPage(path) {
  // node:http preserves the Host header; fetch uses the actual local address.
  const { request } = await import('node:http');
  return new Promise((resolve, reject) => {
    const req = request(base + path, { headers: { host: 'elix.cool', 'x-forwarded-proto': 'https' } }, (res) => {
      let body = '';
      res.setEncoding('utf8');
      res.on('data', (c) => { body += c; });
      res.on('end', () => resolve({ status: res.statusCode, body }));
    });
    req.on('error', reject);
    req.end();
  });
}

async function checkShare(pagePath, expectedAlt) {
  const page = await getPage(pagePath);
  assert.equal(page.status, 200, pagePath);
  const image = meta(page.body, 'og:image');
  assert.ok(image, pagePath + ' has an image');
  assert.match(image, /^https:\/\/elix\.cool\/og\/.+\.png\?v=[a-f0-9]{24}$/);
  assert.equal(meta(page.body, 'og:image:type'), 'image/png');
  assert.equal(meta(page.body, 'og:image:width'), '1200');
  assert.equal(meta(page.body, 'og:image:height'), '630');
  assert.equal(meta(page.body, 'twitter:image'), image);
  assert.ok(meta(page.body, 'og:image:alt').includes(expectedAlt), meta(page.body, 'og:image:alt'));
  assert.equal(meta(page.body, 'twitter:image:alt'), meta(page.body, 'og:image:alt'));
  const url = new URL(image);
  const response = await fetch(base + url.pathname + url.search);
  assert.equal(response.status, 200);
  assert.equal(response.headers.get('content-type'), 'image/png');
  assert.equal(response.headers.get('x-content-type-options'), 'nosniff');
  assertPng(Buffer.from(await response.arrayBuffer()));
  return { image, etag: response.headers.get('etag'), cache: response.headers.get('cache-control'), html: page.body };
}

try {
  const first = await checkShare('/boards/general', '看板：公共討論');
  assert.match(first.cache, /max-age=60/);
  await checkShare('/boards/general/threads/t1', '討論串：討論串標題');
  await checkShare('/content/comment/c1', '回覆：匿名回覆的內容');

  topicRequests = 0;
  const delib = await checkShare('/deliberations/' + id, '已驗證參與者 7/20');
  assert.equal(topicRequests, 2, 'page and image each fetch both cohorts in one request');
  assert.match(delib.cache, /no-cache/);
  assert.ok(delib.html.includes('og:image:alt'));
  assert.doesNotMatch(meta(delib.html, 'og:image:alt'), /%|99/);
  await checkShare('/boards/general/deliberations/' + id, '全體意見 42/25');

  boardTitle = '更新後的看板';
  const changed = await checkShare('/boards/general', '更新後的看板');
  assert.notEqual(changed.image, first.image, 'copy changes produce a new image URL');
  const staleUrl = new URL(first.image);
  const stale = await fetch(base + staleUrl.pathname + staleUrl.search);
  assert.match(stale.headers.get('cache-control'), /no-cache/);
  assert.equal(stale.headers.get('etag'), changed.etag);

  const unchanged = await fetch(base + '/og/boards/general.png', { headers: { 'if-none-match': changed.etag } });
  assert.equal(unchanged.status, 304);
  const head = await fetch(base + '/og/boards/general.png', { method: 'HEAD' });
  assert.equal(head.status, 200);
  assert.equal((await head.arrayBuffer()).byteLength, 0);
  assert.ok(Number(head.headers.get('content-length')) > 0);

  for (const path of [
    '/og/boards/general.svg',
    '/og/boards/general/threads/t1.svg',
    '/og/content/comment/c1.svg',
    '/og/deliberations/' + id + '.svg',
  ]) {
    const legacy = await fetch(base + path, { redirect: 'manual' });
    assert.equal(legacy.status, 302, path);
    assert.equal(legacy.headers.get('cache-control'), 'no-store');
    const target = legacy.headers.get('location');
    assert.match(target, /\.png\?v=/);
    assertPng(Buffer.from(await (await fetch(base + target)).arrayBuffer()));
  }

  contentVisible = false;
  assert.equal((await fetch(base + '/og/content/comment/c1.png')).status, 404);
  assert.equal((await fetch(base + '/og/content/comment/c1.svg', { redirect: 'manual' })).status, 404);
  const savedReports = topic.reports;
  topic.last_safe = { ...savedReports.all_accounts, participant_count: 999 };
  for (const status of ['under_review', 'review', 'recomputing', 'privacy_suppressed', 'unavailable']) {
    topic.reports = {
      all_accounts: { status, cohort: 'all_accounts', reason_codes: [status] },
      verified_human: { status, cohort: 'verified_human', reason_codes: [status] },
    };
    const hidden = buildDeliberationCard(topic);
    for (const output of [renderDynamicOgSvg(hidden), buildOgImageAlt(hidden)]) {
      assert.match(output, /暫時無法顯示/);
      assert.doesNotMatch(output, /999|42\/25|42 個帳號|7\/20/);
    }
  }
  topic.reports = savedReports;
  topicStatus = 404;
  assert.equal((await fetch(base + '/og/deliberations/' + id + '.png')).status, 404);
  topicStatus = 200;
  topic.visibility = 'private';
  assert.equal((await fetch(base + '/og/deliberations/' + id + '.png')).status, 404);
  delete topic.visibility;

  for (const path of ['/og-assets/NotoSansTC-Regular.otf', '/og-assets/resvg/index_bg.wasm',
    '/node_modules/@resvg/resvg-wasm/index_bg.wasm', '/src/og_png.mjs', '/src/og_png_worker.mjs']) {
    assert.equal((await fetch(base + path)).status, 404, path);
  }
  assertPng(Buffer.from(await (await fetch(base + '/og/default.png')).arrayBuffer()));
  const defaults = renderMetaTags({ title: 'Elix', canonicalUrl: 'https://elix.cool/boards/general' },
    { defaultImage: 'https://cdn.example/default.svg?old=1' });
  assert.equal(meta(defaults, 'og:image'), 'https://elix.cool/og/default.png');

  const escaped = renderDynamicOgSvg({ kind: 'content', title: '<script>&"\u0000😀', subtitle: '測試' });
  assert.doesNotMatch(escaped, /<script>|\u0000/);
  assert.match(escaped, /&lt;script&gt;/);
  assert.match(escaped, /😀/);
  const chinese = await renderOgPng(renderDynamicOgSvg({ title: '台灣公共討論' }));
  const empty = await renderOgPng(renderDynamicOgSvg({ title: ' ' }));
  assertPng(chinese);
  assert.notDeepEqual(chinese, empty);

  topic.reports.verified_human = { status: 'below_threshold', participant_count: 0, threshold: 12 };
  assert.match(renderDynamicOgSvg(buildDeliberationCard(topic)), /已驗證參與者 0\/12/);
  topic.reports.verified_human = { status: 'below_threshold', threshold: 12 };
  const beforeSnapshot = await checkShare('/deliberations/' + id, '已驗證參與者暫時無法顯示');
  assert.doesNotMatch(meta(beforeSnapshot.html, 'og:image:alt'), /已驗證參與者 0|已驗證參與者 \d+|%/);
  for (const output of [renderDynamicOgSvg(buildDeliberationCard(topic)), buildOgImageAlt(buildDeliberationCard(topic))]) {
    assert.match(output, /暫時無法顯示/);
    assert.doesNotMatch(output, /尚未公開比例|已驗證參與者 \d+|0\/12|undefined|null/);
  }

  const readyReport = savedReports.all_accounts;
  const belowReport = { status: 'below_threshold', participant_count: 7, threshold: 20, as_of: '2027-01-01T00:00:00Z' };
  const allBelow = { ...belowReport, participant_count: 11, threshold: 25 };
  const verifiedBelow = { ...belowReport, cohort: 'verified_human' };
  const verifiedReady = { ...readyReport, cohort: 'verified_human', participant_count: 60, threshold: 50 };
  for (const [all, verified, allText, verifiedText] of [
    [allBelow, verifiedBelow, '全體意見 11/25', '已驗證參與者 7/20'],
    [readyReport, verifiedBelow, '全體意見 42/25', '已驗證參與者 7/20'],
    [readyReport, verifiedReady, '全體意見 42/25', '已驗證參與者 60/50'],
  ]) {
    topic.reports = { all_accounts: all, verified_human: verified };
    topic.source_urls = ['https://example.org/news'];
    topic.ai_assisted = true;
    const card = buildDeliberationCard(topic);
    const svg = renderDynamicOgSvg(card);
    const page = await getPage('/deliberations/' + id);
    const shareMeta = [...page.body.matchAll(/<meta[^>]+(?:og:|twitter:)[^>]*>/g)].map((m) => m[0]).join('\n');
    assert.ok(shareMeta);
    for (const output of [svg, buildOgImageAlt(card)]) {
      assert.ok(output.includes(topic.prompt), output);
      assert.ok(output.includes(allText), output);
      assert.ok(output.includes(verifiedText), output);
    }
    for (const output of [svg, buildOgImageAlt(card), shareMeta]) {
      assert.doesNotMatch(output, /個帳號|尚未公開比例|同意 60|60%|40%|兩組樣本結果不同|兩組結果不同/);
    }
    assert.doesNotMatch(svg, /參考報導|AI 協作|所有參與這場討論的帳號|公民參與/);
    topic.source_urls = [];
    delete topic.ai_assisted;
  }
  const waitingParser = (await import('../src/deliberation_reports.mjs')).parseDeliberationReports({
    reports: { all_accounts: { status: 'below_threshold', threshold: 25 }, verified_human: verifiedBelow },
  });
  assert.equal(waitingParser.all_accounts.participantCount, null);
  assert.equal(waitingParser.all_accounts.asOf, undefined);
  assert.equal(waitingParser.verified_human.asOf, '2027-01-01T00:00:00Z');
  const invalid = buildOgImageAlt(buildDeliberationCard({ title: 'T', reports: {
    all_accounts: { ...readyReport, threshold: 0 },
    verified_human: { status: 'insufficient', cohort: 'verified_human', reason_codes: ['insufficient_n'] },
  } }));
  assert.match(invalid, /全體意見暫時無法顯示，已驗證參與者暫時無法顯示/);
  topic.reports = savedReports;

  let calls = 0;
  let time = 0;
  const cache = createOgPngCache({
    render: async (svg) => { calls++; await Promise.resolve(); return Buffer.from(svg); },
    maxEntries: 2, maxBytes: 10, maxPending: 2, burst: 4, refillPerSecond: 1,
    now: () => time, versionOf: (svg) => svg,
  });
  await Promise.all([cache.get('a'), cache.get('a'), cache.get('a')]);
  await cache.get('a');
  assert.equal(calls, 1, 'duplicate requests share one render and cached result');
  await cache.get('bbbb');
  await cache.get('cccccc');
  assert.ok(cache.stats().entries <= 2 && cache.stats().bytes <= 10);
  await cache.get('d');
  await assert.rejects(cache.get('e'), OgRenderBusyError);
  await cache.get('d'); // Cache hits remain available when the CPU budget is exhausted.
  time = 1000;
  await cache.get('e');

  let release;
  const blocked = createOgPngCache({
    render: () => new Promise((resolve) => { release = () => resolve(Buffer.from('x')); }),
    maxPending: 1, versionOf: (svg) => svg,
  });
  const waiting = blocked.get('one');
  await assert.rejects(blocked.get('two'), OgRenderBusyError);
  await new Promise((resolve) => setImmediate(resolve));
  release();
  await waiting;
  assert.notEqual(ogImageVersion('one'), ogImageVersion('two'));
  console.log('ok - PNG Open Graph images, metadata, privacy and rendering limits');
} finally {
  web.closeAllConnections();
  relay.closeAllConnections();
  await Promise.all([
    new Promise((resolve) => web.close(resolve)),
    new Promise((resolve) => relay.close(resolve)),
  ]);
}
