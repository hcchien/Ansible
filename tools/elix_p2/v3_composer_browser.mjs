import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { createRequire } from 'node:module';

const { chromium } = createRequire(import.meta.url)('playwright-core');
const browser = await chromium.launch({ channel: 'chrome', headless: true, chromiumSandbox: true });
try {
  const page = await browser.newPage();
  page.setDefaultTimeout(5000);
  const errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('**/*', async route => {
    const url = new URL(route.request().url());
    if (url.origin === 'http://localhost' && /^\/src\/[a-z0-9_]+\.mjs$/.test(url.pathname)) {
      const file = new URL('../../ansible_distribution_frontend' + url.pathname, import.meta.url);
      return route.fulfill({ contentType: 'text/javascript', body: await readFile(file) });
    }
    if (url.href === 'http://localhost/') return route.fulfill({ contentType: 'text/html', body: '<div id="root"></div>' });
    errors.push(url.pathname);
    await route.abort();
  });
  async function open(did) {
    await page.goto('http://localhost/');
    await page.evaluate(async subjectDid => {
      const { createForumUiApp } = await import('/src/forum_ui_app.mjs');
      const { buildAppViewModel, PAGE_IDS } = await import('/src/state_model.mjs');
      const session = {authenticated:true, subjectDid, authRail:'v3_hosted', capabilities:{canReply:true, canPost:true}};
      const route = {pageId:PAGE_IDS.thread, params:{boardId:'general', threadId:'t1'}};
      const board = {id:'general',title:'General'};
      const forum = {boards:[board], board, thread:{id:'t1',title:'Title',authorDid:'did:test:author',posts:[]},capabilities:{canReply:true}};
      const viewModel = buildAppViewModel({session,route,forum});
      window.writes = [];
      const submit = async data => {
        window.writes.push([data.entityId, data.idempotencyKey]);
        return {accepted:window.writes.length > 1};
      };
      await createForumUiApp({
        root: document.querySelector('#root'), sessionLifecycle:{},
        pageController:{loadCurrentRoute:async () => ({route,session,viewModel})},
        forumDataAdapter:{submitReplyDraft:submit, submitThreadDraft:submit},
      }).start();
    }, did);
  }
  const alice = 'did:test:a';
  const reply = page.locator('[data-reply-body]');
  const canary = 'draftCanary 草稿';
  await open(alice);
  await reply.fill(canary);
  await page.waitForFunction(() => /加密|encrypted/.test(document.querySelector('[data-draft-status="reply"]').textContent));
  const stored = await page.evaluate(async () => {
    const db = await new Promise(resolve => { indexedDB.open('elix-drafts').onsuccess = e => resolve(e.target.result); });
    const rows = await new Promise(resolve => { db.transaction('drafts').objectStore('drafts').getAll().onsuccess = e => resolve(e.target.result); });
    db.close();
    return JSON.stringify([rows, localStorage, sessionStorage]);
  });
  assert.ok(stored.includes('ciphertext') && !stored.includes('draftCanary'));
  await open('did:test:b');
  assert.equal(await reply.inputValue(), '');
  await open(alice);
  await page.waitForFunction(value => document.querySelector('[data-reply-body]').value === value, canary);
  assert.deepEqual(await page.evaluate(() => writes), []);
  const send = page.locator('[data-action="submit-reply-draft"]');
  await send.click();
  await page.waitForFunction(() => writes.length === 1 && !document.querySelector('[data-reply-body]').disabled);
  assert.equal(await reply.inputValue(), canary);
  await send.click();
  await page.waitForFunction(() => writes.length === 2 && !document.querySelector('[data-reply-body]').value);
  const [one,two] = await page.evaluate(() => writes);
  assert.ok(one[0] && one[1]);
  assert.deepEqual(one,two);
  await open(alice);
  assert.equal(await reply.inputValue(), '');
  const openPost = () => page.evaluate(() => {
    const button = document.createElement('button');
    button.dataset.action = 'new-thread';
    button.dataset.boardId = 'general';
    document.getElementById('root').append(button);
    button.click();
  });
  await openPost();
  await page.locator('[data-thread-draft-title]').fill('A title');
  await page.locator('[data-thread-draft-body]').fill(canary);
  await page.locator('[data-action="keep-thread-draft"]').click();
  await page.locator('[data-thread-draft-form]').waitFor({state:'detached'});
  await open(alice);
  await openPost();
  await page.waitForFunction(value => document.querySelector('[data-thread-draft-body]').value === value, canary);
  assert.equal(await page.locator('[data-thread-draft-title]').inputValue(), 'A title');
  await page.locator('[data-action="submit-thread-draft"]').click();
  assert.deepEqual(await page.evaluate(() => writes), []);
  const confirm = page.locator('[data-action="confirm-thread-draft"]');
  await confirm.click();
  await page.waitForFunction(() => writes.length === 1 && !document.querySelector('[data-action="confirm-thread-draft"]').disabled);
  await confirm.click();
  await page.locator('[data-thread-draft-form]').waitFor({state:'detached'});
  const attempts = await page.evaluate(() => writes);
  assert.equal(attempts.length, 2);
  assert.deepEqual(attempts[0],attempts[1]);
  assert.deepEqual(errors, []);
  console.log('Chrome encrypted composer restore, isolation, retry and cleanup passed');
} finally {
  await browser.close();
}
