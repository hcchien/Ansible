import { createRequire } from 'node:module';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { once } from 'node:events';
import { createFrontendServer } from '../../ansible_distribution_frontend/server.mjs';
const read = (p) => JSON.parse(readFileSync(new URL(p, import.meta.url)));
const items = read('../../ansible_relay/phoenix/priv/taste.json');
const cases = read('cases.json');
const { chromium } = createRequire(import.meta.url)('playwright-core');
const server = createFrontendServer({ relayBaseUrl: 'http://127.0.0.1:1' });
server.listen(0, '127.0.0.1');
await once(server, 'listening');
const browser = await chromium.launch({ channel: 'chrome', headless: true, chromiumSandbox: true });
try {
  const page = await browser.newPage({ viewport: { width: 390, height: 844 } });
  page.setDefaultTimeout(4000);
  const seen = [],
    trace = [];
  let paused = false,
    revoked = false;
  page.on('console', (m) => trace.push(m.text()));
  page.on('request', (r) => trace.push(r.url(), r.postData() ?? ''));
  page.on('dialog', async (d) => d.accept());
  const model = read('../../ansible_relay/phoenix/priv/taste_examples.json');
  const pageErrors = [];
  page.on('pageerror', (e) => pageErrors.push(e.message));
  await page.route('**/pilot', (r) =>
    r.fulfill({
      contentType: 'text/html',
      body: '<elix-taste thread="p1" board="general"></elix-taste>',
    }),
  );
  await page.route('**/taste/**', (r) => {
    const req = r.request(),
      url = new URL(req.url()),
      domain = url.searchParams.get('domain');
    seen.push([req.method(), req.postData(), url.search]);
    const reviews = cases
      .find((c) => c.domain === domain)
      ?.reviews.map((x) => ({ ...x, handle: x.author, title: '原文' }));
    return r.fulfill({
      json: domain
        ? {
            complete: true,
            paused,
            assist: model[domain],
            catalog_version: 1,
            items: items.filter((i) => i.domain === domain),
            reviews: revoked ? [] : reviews,
          }
        : { author: 'Alice', revision: 1, version: 0, audit: [] },
    });
  });
  await page.goto('http://127.0.0.1:' + server.address().port + '/pilot');
  await page.evaluate(async () => {
    const { registerTaste } = await import('/src/taste_panel.mjs');
    const listeners = new Set();
    let id = null;
    window.change = (next = 'Bob') => {
      id = next;
      listeners.forEach((f) => f());
    };
    registerTaste(
      {
        onAccountChange: (f) => {
          listeners.add(f);
          return () => listeners.delete(f);
        },
        getState: () => ({ viewModel: { subjectDid: id } }),
      },
      async (key) => (key === 'cinema' ? { id: key, taste_domains: ['film'] } : key),
    );
  });
  const click = (t) => page.getByText(t, { exact: true }).first().click();
  await click('找口味相近的人 · 公開心得');
  await click('啟用本機配對');
  await page.locator('#food0').waitFor();
  await page.setViewportSize({ width: 320, height: 640 });
  await page.evaluate(() => (document.documentElement.style.fontSize = '200%'));
  assert.ok(
    await page
      .locator('select:visible')
      .evaluateAll(
        (nodes) =>
          nodes.length > 0 &&
          nodes.every(
            (n) => n.getAttribute('aria-label') || n.labels?.[0]?.firstChild?.textContent?.trim(),
          ),
      ),
    'select labels',
  );
  assert.ok(
    await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth),
    'taste horizontal overflow',
  );
  assert.ok(
    await page
      .locator('button:visible')
      .evaluateAll((nodes) => nodes.every((n) => n.getBoundingClientRect().height >= 44)),
    'button height',
  );
  await page.locator('#search').fill('不存在的分店');
  assert.match(await page.locator('#found').textContent(), /找不到/);
  await page.locator('#search').fill('');
  await page.evaluate(() => (document.documentElement.style.fontSize = ''));
  await page.setViewportSize({ width: 390, height: 844 });
  for (let i = 0; i < 8; i++) await page.locator('#food' + i).selectOption('like');
  await click('更新比較');
  await page.getByText(/共同 8 項，6 項同向，2 項異向/).waitFor();
  assert.match(
    await page
      .getByText(/作者頁/)
      .first()
      .getAttribute('href'),
    /^#\/profiles\//,
  );
  const author = page.locator('article details').filter({ hasText: '的美食公開心得' }).first();
  await author.locator('summary').click();
  assert.ok((await author.locator('a').count()) >= 8);
  await click('只關注這位作者的美食');
  await page.locator('#domain').selectOption('film');
  await page.locator('#film0').waitFor();
  await click('只看本領域關注');
  await page.getByText(/尚無符合條件/).waitFor();
  await page.evaluate(() => window.change());
  await click('找口味相近的人 · 公開心得');
  await click('啟用本機配對');
  assert.equal(await page.locator('#food0').inputValue(), 'skip');
  await page.locator('#food0').selectOption('like');
  await click('更新比較');
  await page.getByText('共同經驗不足', { exact: false }).first().waitFor();
  // Both panels use the same in-memory preferences. Clearing one must also
  // invalidate the other's rendered form, including its unsaved controls.
  const other = page.locator('elix-taste').nth(1);
  await page.evaluate(() => {
    const clone = document.querySelector('elix-taste').cloneNode();
    clone.setAttribute('thread', 'p2');
    document.body.append(clone);
  });
  await other.getByText('找口味相近的人 · 公開心得').click();
  await other.getByText('啟用本機配對').click();
  assert.equal(await other.locator('#food0').inputValue(), 'like');
  await page.locator('elix-taste').first().locator('#target').selectOption('food0');
  await page.locator('elix-taste').first().getByText('清除此領域').click();
  await other.locator('#food0').waitFor({ state: 'detached' });
  assert.equal(await page.locator('#target').inputValue(), '');
  await other.evaluate((el) => {
    el.remove();
    if (el.shadowRoot.childElementCount) throw Error('detached preferences');
  });
  assert.equal(await page.locator('#food0').inputValue(), 'skip');
  revoked = true;
  await click('更新比較');
  await page.getByText(/尚無符合條件/).waitFor();
  assert.equal(await page.getByText('原文').count(), 0);
  await page.context().setOffline(true);
  await page.locator('#food0').waitFor({ state: 'detached' });
  await page.context().setOffline(false);
  assert.equal(await page.locator('#food0').count(), 0);
  await page.evaluate(() => window.change('Alice'));
  revoked = false;
  await click('找口味相近的人 · 公開心得');
  await click('讓這篇心得參與品味配對');
  const count = trace.length;
  await page.locator('#excerpt').fill('synthetic_private_884，魚很新鮮，可惜太吵');
  await click('幫我整理這篇心得');
  assert.equal(await page.locator('#authorflavor').inputValue(), '');
  await click('採用');
  await click('略過建議');
  assert.equal(await page.locator('#authorflavor').inputValue(), 'like');
  assert.equal(await page.locator('#authorambience').inputValue(), '');
  assert.equal(trace.length, count);
  await page.evaluate(() => window.change(null));
  assert.equal(await page.locator('#excerpt').count(), 0);
  paused = true;
  await click('找口味相近的人 · 公開心得');
  await page
    .getByText(/配對暫停/)
    .first()
    .waitFor();
  assert.equal(await page.locator('[data-do="toggle"]').count(), 0);
  assert.equal(await page.evaluate(() => localStorage.length + sessionStorage.length), 0);
  assert.ok(!trace.join('').includes('synthetic_private_884'));
  assert.ok(!trace.some((x) => x.includes('/deliberations')));
  assert.ok(
    seen.every(
      ([m, p, q]) => m === 'GET' && !p && ['', '?domain=food', '?domain=film'].includes(q),
    ),
  );
  paused = false;
  await page.evaluate(() => {
    document.body.innerHTML = '<elix-taste board="cinema" thread="p1"></elix-taste>';
  });
  await click('找口味相近的人 · 公開心得');
  await page.locator('#domain').waitFor();
  assert.equal(await page.locator('#domain').inputValue(), 'film');
  assert.equal(await page.locator('#domain option').count(), 1);
  const actions = [];
  const activity = {
    domain: 'film',
    day: '2026-12-21',
    period: '晚上',
    area: '北部',
    until: 10000,
    members: {},
  };
  let event = null;
  await page.route('**/companions/p1', (r) => {
    if (r.request().method() === 'POST') {
      const body = r.request().postDataJSON();
      actions.push(body);
      if (body.action === 'invite') event = activity;
      if (body.action === 'join') event.members.Bob = { handle: 'Bob', confirmed: false };
      if (body.action === 'confirm') event.members.Bob.confirmed = true;
      if (body.action === 'leave') delete event.members.Bob;
      if (body.action === 'cancel') event = null;
    }
    return r.fulfill({
      json: { version: actions.length, revision: 1, now: 1, author: 'Alice', event },
    });
  });
  await page.evaluate(async () => {
    document.body.replaceChildren();
    let user = 'Alice',
      refresh;
    const { registerCompanions } = await import('/src/companions.mjs');
    registerCompanions(
      {
        getState: () => ({ viewModel: { subjectDid: user } }),
        onAccountChange: (f) => {
          refresh = f;
        },
      },
      async () => [{ id: 'general', companions: true }],
    );
    window.switchMember = (name) => {
      user = name;
      refresh();
    };
    document.body.innerHTML = '<elix-companions board="general" thread="p1"></elix-companions>';
  });
  async function openAs(name) {
    await page.evaluate((x) => window.switchMember(x), name);
    await click('公開找伴');
  }
  await click('公開找伴');
  await page.addStyleTag({ url: '/src/styles.css' });
  await page.setViewportSize({ width: 320, height: 640 });
  await page.locator('select').first().selectOption('film');
  assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  await page.locator('input[type=date]').fill('2026-12-21');
  assert.equal(actions.length, 0);
  await click('預覽並公開邀約');
  await page.getByText('取消活動').waitFor();
  await openAs('Bob');
  await click('公開表達參加意願');
  await page.getByText(/等待主辦人確認/).waitFor();
  await openAs('Alice');
  await click('確認參加');
  await page.getByText(/雙方已確認/).waitFor();
  await openAs('Bob');
  await click('退出活動');
  await page.getByText('公開表達參加意願').waitFor();
  await openAs('Alice');
  await click('取消活動');
  await page.getByText('預覽並公開邀約').waitFor();
  assert.deepEqual(
    actions.map((x) => x.action),
    ['invite', 'join', 'confirm', 'leave', 'cancel'],
  );
  assert.ok(actions.every((x, i) => x.consent === true && x.version === i && x.revision === 1));
  assert.equal(actions[2].target, 'Bob');
  assert.deepEqual(pageErrors, []);
  console.log(
    'Chrome: scoped taste comparison, account change, invitation, join, confirmation, exit',
  );
} finally {
  await browser.close();
  server.close();
}
