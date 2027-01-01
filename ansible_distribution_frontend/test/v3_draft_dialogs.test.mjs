import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import { DRAFT_TRANSLATIONS, draftText } from '../src/v3_draft_copy.mjs';
import { leaveEditorDraft } from '../src/v3_draft_dialog.mjs';
import { createComposerCache } from '../src/v3_composer_cache.mjs';
import { createMemoryDraftStorage } from '../src/v3_draft_storage.mjs';
import { createDraftSyncRuntime } from '../src/v3_draft_sync_runtime.mjs';

class El {
  constructor(doc, tag) {
    this.ownerDocument = doc; this.tagName = tag.toUpperCase(); this.children = [];
    this.attrs = {}; this.listeners = {}; this.textContent = ''; this.disabled = false; this.open = false;
  }
  append(...nodes) { for (const n of nodes) { n.parentElement = this; this.children.push(n); } }
  replaceChildren(...nodes) { this.children = []; this.append(...nodes); }
  remove() {
    if (this.parentElement) this.parentElement.children = this.parentElement.children.filter((n) => n !== this);
    this.parentElement = null;
  }
  setAttribute(k, v) { this.attrs[k] = String(v); }
  getAttribute(k) { return this.attrs[k] ?? null; }
  removeAttribute(k) { delete this.attrs[k]; }
  addEventListener(k, fn) { (this.listeners[k] ??= []).push(fn); }
  showModal() { this.open = true; }
  close() { this.open = false; for (const fn of this.listeners.close ?? []) fn({}); }
  focus() { this.ownerDocument.activeElement = this; }
  all() { return this.children.flatMap((n) => [n, ...n.all()]); }
  text() { return [this.textContent, ...this.children.map((n) => n.text())].filter(Boolean).join(' '); }
}
function fakeDocument() {
  const doc = { createElement(tag) { return new El(doc, tag); } };
  doc.body = new El(doc, 'body');
  return doc;
}
const tick = () => new Promise((r) => setTimeout(r, 10));
async function until(fn) {
  for (let i = 0; i < 100; i++) {
    const value = fn();
    if (value) return value;
    await tick();
  }
  throw new Error('timed out waiting for UI');
}
const modal = (doc, kind) => doc.body.children.find((n) => n.attrs['data-draft-dialog'] === kind);
const buttons = (d) => d.all().filter((n) => n.tagName === 'BUTTON');
const action = (d, value) => buttons(d).find((n) => n.attrs['data-draft-dialog-action'] === value);

const tests = [];
const test = (name, fn) => tests.push({ name, fn });

test('refreshAllDraftStatuses updates home, thread and reply draft statuses without recursion', () => {
  const source = readFileSync(new URL('../src/forum_ui_app.mjs', import.meta.url), 'utf8');
  const start = source.indexOf('  function updateDraftStatus(slot) {');
  const end = source.indexOf('  function ensureDraftSync() {');
  assert.ok(start >= 0 && end > start);
  const fnSource = source.slice(start, end);
  const refresh = fnSource.slice(fnSource.indexOf('function refreshAllDraftStatuses()'));
  assert.doesNotMatch(refresh.slice(refresh.indexOf('{')), /refreshAllDraftStatuses\s*\(/);

  const homeSlot = { status: 'saved' };
  const threadDraft = { slot: { status: 'restored' } };
  const replyDraft = { slot: { status: 'failed' } };
  const labels = Object.fromEntries(['home', 'thread', 'reply'].map((n) => [n, { textContent: '', parentElement: null }]));
  const context = {
    homeSlot, threadDraft, replyDraft,
    root: { querySelector(selector) {
      const m = selector.match(/data-draft-status="([^"]+)"/);
      return m ? labels[m[1]] : null;
    } },
    draftSyncRuntime: {
      bridge: { statusFor(slot) { return slot === homeSlot ? 'synced' : 'syncOff'; } },
      copy: { synced: '已加密同步', off: '只在這台裝置' },
    },
    copy: (zh) => zh,
  };
  vm.runInNewContext(fnSource + '\nrefreshAllDraftStatuses();', context, { timeout: 1000 });
  assert.equal(labels.home.textContent, '已加密同步');
  assert.equal(labels.thread.textContent, '只在這台裝置');
  assert.equal(labels.reply.textContent, '無法存取本機草稿，請先複製內容');

  homeSlot.status = 'saving';
  vm.runInNewContext('refreshAllDraftStatuses();', context, { timeout: 1000 });
  assert.equal(labels.home.textContent, '正在儲存…');
  assert.match(source, /runtime\.bridge\.subscribe\(\(\) => refreshAllDraftStatuses\(\)\)/);
  assert.ok((source.match(/refreshAllDraftStatuses\(\)/g) ?? []).length >= 3);
});

test('drafts copy has matching zh-Hant and English keys', () => {
  assert.deepEqual(Object.keys(DRAFT_TRANSLATIONS['zh-Hant']).sort(), Object.keys(DRAFT_TRANSLATIONS.en).sort());
});

test('leaving the editor offers three choices and stays open if saving locally fails', async () => {
  const doc = fakeDocument();
  const storage = createMemoryDraftStorage();
  let fail = true;
  const cache = createComposerCache({
    ...storage,
    async putDraft(owner, draft) {
      if (fail) throw new Error('write failed');
      return storage.putDraft(owner, draft);
    },
  });
  const draft = { title: '標題', body: '內容' };
  draft.slot = cache.open('did:elix:alice', ['post', 'discussion', 'b'], () => {});

  let pending = leaveEditorDraft({ document: doc, locale: 'zh-Hant', draft, cache });
  let d = modal(doc, 'leave');
  assert.ok(d.open);
  assert.deepEqual(buttons(d).map((b) => b.textContent), ['繼續撰寫', '保留草稿並關閉', '捨棄草稿']);
  assert.ok(d.text().includes('選擇保留時，草稿會加密儲存在這台裝置。捨棄後無法復原。'));
  assert.equal(doc.activeElement.textContent, '繼續撰寫');

  await action(d, 'keep').onclick();
  assert.ok(modal(doc, 'leave'), 'editor dialog remains open');
  assert.ok(d.text().includes('無法儲存草稿，請勿關閉此頁。'));
  assert.equal(action(d, 'keep').disabled, false);

  fail = false;
  await action(d, 'keep').onclick();
  assert.equal(await pending, 'keep');
  assert.equal(doc.body.children.length, 0);
  assert.equal((await storage.listDrafts('did:elix:alice'))[0].body, '內容');

  pending = leaveEditorDraft({ document: doc, locale: 'en', draft, cache });
  d = modal(doc, 'leave');
  for (const fn of d.listeners.cancel) fn({ preventDefault() {} });
  assert.equal(await pending, 'continue');
  assert.equal((await storage.listDrafts('did:elix:alice')).length, 1);

  pending = leaveEditorDraft({ document: doc, locale: 'en', draft, cache });
  d = modal(doc, 'leave');
  await action(d, 'discard').onclick();
  assert.equal(await pending, 'discard');
  assert.equal((await storage.listDrafts('did:elix:alice')).length, 0);
});

function memoryStorage() {
  const m = new Map();
  return { getItem: (k) => m.get(k) ?? null, setItem: (k, v) => m.set(k, String(v)), removeItem: (k) => m.delete(k) };
}

test('settings use a modal, require confirmation for undecryptable drafts, and prevent duplicate requests', async () => {
  const doc = fakeDocument();
  let enabled = true;
  let deletes = 0;
  let failDisable = false;
  const client = {
    async ensureDefaultDraftSync() { return { enabled, unset: false }; },
    async getAllDrafts() {
      return [
        { id: 'flutter-1', kind: 'post', title: '', body: 'from flutter', metadata: {}, revision: 1 },
        { id: 'locked-1', kind: 'post', title: '', body: '', metadata: {}, revision: 1, decryptError: new Error('locked') },
      ];
    },
    async setDraftSyncPreference(args) {
      if (failDisable) throw new Error('offline');
      assert.equal(args.deleteEnvelopes, true);
      deletes++;
      enabled = args.enabled;
      return { enabled, unset: false };
    },
  };
  const storage = createMemoryDraftStorage();
  const rt = createDraftSyncRuntime({
    draftsClient: client, draftStorage: storage, localStorageLike: memoryStorage(),
    keyProvider: { async getKey() { return null; } }, documentLike: doc, locale: () => 'zh-Hant',
  });
  const oldConfirm = globalThis.confirm;
  globalThis.confirm = () => { throw new Error('native confirm must not be used'); };
  try {
    const container = doc.createElement('section');
    doc.body.append(container);
    const toggle = () => container.all().find((n) => 'data-draft-sync-toggle' in n.attrs);
    await rt.mountSettings(container, 'did:elix:alice');

    let pending = toggle().onclick();
    let d = await until(() => modal(doc, 'disable'));
    assert.equal(d.children[0].textContent, '關閉草稿同步？');
    assert.equal(d.children[1].textContent, draftText('zh-Hant', 'drafts.disable.body'));
    assert.deepEqual(buttons(d).map((b) => b.textContent), ['取消', '關閉並刪除伺服器副本']);
    assert.equal(toggle().disabled, true);
    assert.deepEqual(await rt.turnOff('did:elix:alice'), { changed: false, busy: true });
    await action(d, 'cancel').onclick();
    await pending;
    assert.equal(deletes, 0);
    assert.equal(toggle().disabled, false);

    pending = toggle().onclick();
    d = await until(() => modal(doc, 'disable'));
    await action(d, 'confirm').onclick();
    d = await until(() => modal(doc, 'undecryptable'));
    assert.ok(d.text().includes('有 1 份伺服器草稿無法在這台裝置解密'));
    assert.deepEqual(buttons(d).map((b) => b.textContent), ['先用 Recovery Code 解鎖', '取消', '仍要關閉並刪除']);
    await action(d, 'unlock').onclick();
    const info = await until(() => modal(doc, 'unlock-unavailable'));
    assert.equal(deletes, 0);
    await action(info, 'cancel').onclick();

    d = await until(() => modal(doc, 'undecryptable'));
    failDisable = true;
    await action(d, 'force').onclick();
    await pending;
    assert.ok(container.text().includes('無法更新同步設定，請再試一次。'));
    assert.ok(container.text().includes('目前：同步開啟'));
    assert.equal(toggle().disabled, false);

    failDisable = false;
    pending = toggle().onclick();
    d = await until(() => modal(doc, 'disable'));
    await action(d, 'confirm').onclick();
    d = await until(() => modal(doc, 'undecryptable'));
    await action(d, 'force').onclick();
    await pending;
    assert.equal(deletes, 1);
    assert.ok(container.text().includes('已關閉同步，草稿只保存在這台裝置'));
    assert.equal((await storage.getDraft('did:elix:alice', 'flutter-1')).body, 'from flutter');

    const local = container.all().find((n) => 'data-local-drafts' in n.attrs);
    local.open = true;
    await local.ontoggle();
    assert.ok(local.text().includes('from flutter'));
  } finally {
    globalThis.confirm = oldConfirm;
  }
});

let failed = 0;
for (const { name, fn } of tests) {
  try { await fn(); console.log('ok -', name); }
  catch (error) { failed++; console.error('not ok -', name); console.error(error); }
}
if (failed) process.exit(1);
