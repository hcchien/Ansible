import assert from 'node:assert/strict';
import { webcrypto } from 'node:crypto';
import { createAesGcmDraftCipher, createInMemoryDraftKeyProvider } from '../src/v3_draft_crypto.mjs';
import { createV3DraftsClient } from '../src/v3_drafts_client.mjs';
import { createMemoryDraftStorage } from '../src/v3_draft_storage.mjs';
import { createComposerCache } from '../src/v3_composer_cache.mjs';
import { createDraftSyncRuntime } from '../src/v3_draft_sync_runtime.mjs';

const OWNER = 'did:elix:alice';
const id = (n) => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const tests = [];
const test = (name, fn) => tests.push({ name, fn });
const tick = (ms = 30) => new Promise((r) => setTimeout(r, ms));
const response = (status, body) => ({ ok: status >= 200 && status < 300, status, headers: { get: () => null }, async json() { return body; } });

export async function setupDraftDisable({ count = 53, undecryptable = false, choices = [], locked = false } = {}) {
  const keyProvider = createInMemoryDraftKeyProvider({ cryptoImpl: webcrypto });
  const otherKeys = createInMemoryDraftKeyProvider({ cryptoImpl: webcrypto });
  const cipher = createAesGcmDraftCipher({ keyProvider, cryptoImpl: webcrypto });
  const storage = createMemoryDraftStorage({ cryptoImpl: webcrypto });
  const rows = new Map();
  const calls = [];
  const state = { enabled: true, failPage: false, failWrite: false, repeatedCursor: false, malformed: false };
  const client = createV3DraftsClient({ relayBaseUrl: 'https://elix.cool', cipher, fetchImpl: async () => { throw new Error('unused'); } });
  const other = createV3DraftsClient({ relayBaseUrl: 'https://elix.cool',
    cipher: createAesGcmDraftCipher({ keyProvider: otherKeys, cryptoImpl: webcrypto }),
    fetchImpl: async () => { throw new Error('unused'); } });

  for (let n = 1; n <= count; n++) {
    const isReply = n === 2;
    const isWeb = n === 3 || n === 4;
    const target = ['post', 'discussion', 'board-' + n];
    const draftId = id(n);
    const metadata = isWeb ? { composer_slot: 'composer-web-' + n, composer_target: target } : {};
    const draft = isReply
      ? { id: draftId, kind: 'reply', board_id: 'b1', thread_id: 't1', body: 'flutter reply', title: '', metadata }
      : { id: draftId, kind: 'post', post_type: 'discussion', board_id: 'board-' + n, title: 'title ' + n, body: 'body ' + n, metadata };
    const wire = await client.toWireDraftPayload({ ownerDid: OWNER, draft, baseRevision: 0 });
    let row = { id: draftId, kind: wire.kind, envelope: wire.envelope, revision: 1 };
    if (n === 5) row = { ...row, summaryOnly: true };
    rows.set(draftId, row);
  }
  if (undecryptable) {
    const wire = await other.toWireDraftPayload({ ownerDid: OWNER, draft: { id: id(99), kind: 'post', body: 'other key' }, baseRevision: 0 });
    rows.set(id(99), { id: id(99), kind: 'post', envelope: wire.envelope, revision: 1 });
  }

  const fetchImpl = async (url, init = {}) => {
    const u = new URL(url, 'https://elix.cool');
    const method = init.method ?? 'GET';
    const body = init.body ? JSON.parse(init.body) : null;
    calls.push({ method, path: u.pathname, query: Object.fromEntries(u.searchParams), body });
    if (u.pathname === '/api/v3/draft-sync') {
      if (method === 'PUT') {
        state.enabled = body.enabled === true;
        if (!state.enabled) {
          state.localAtDelete = await storage.listDrafts(OWNER);
          rows.clear();
        }
      }
      return response(200, { configured: true, enabled: state.enabled, updated_at: 'x' });
    }
    if (u.pathname === '/api/v3/drafts' && method === 'GET') {
      const start = Number(u.searchParams.get('cursor') ?? 0);
      if (state.failPage && start > 0) return response(500, { error: 'server_error' });
      if (state.malformed) return response(200, {});
      const all = [...rows.values()];
      const page = all.slice(start, start + 50).map((r) => {
        if (!r.summaryOnly) return r;
        const { envelope, summaryOnly, ...rest } = r;
        return rest;
      });
      const next = start + 50 < all.length ? String(start + 50) : null;
      return response(200, { drafts: page, next_cursor: state.repeatedCursor ? '50' : next });
    }
    const match = u.pathname.match(/^\/api\/v3\/drafts\/([^/]+)$/);
    if (match && method === 'GET') {
      const row = rows.get(decodeURIComponent(match[1]));
      return row ? response(200, { draft: row }) : response(404, { error: 'not_found' });
    }
    return response(404, { error: 'not_found' });
  };
  const wrapped = {
    ...storage,
    async putDraft(owner, draft) {
      if (state.failWrite) throw new Error('local write failed');
      return storage.putDraft(owner, draft);
    },
  };
  const cache = createComposerCache(wrapped);
  const dialogs = [];
  const sequence = [...choices];
  const memory = new Map();
  const localStorageLike = {
    getItem: (k) => memory.get(k) ?? null,
    setItem: (k, v) => memory.set(k, String(v)),
    removeItem: (k) => memory.delete(k),
  };
  const options = {
    relayBaseUrl: 'https://elix.cool', fetchImpl, draftStorage: wrapped,
    keyProvider, localStorageLike, cryptoImpl: webcrypto, exclusiveLocal: cache.exclusive,
    debounceMs: 10000,
    dialogImpl: async (dialog) => {
      dialogs.push(dialog);
      return sequence.length ? sequence.shift() : dialog.kind === 'initial' ? 'confirm' : 'cancel';
    },
  };
  const rt = createDraftSyncRuntime(options);
  const deleted = () => calls.some((c) => c.method === 'PUT' && c.path === '/api/v3/draft-sync' && c.body.enabled === false);
  return { rt, options, storage, rows, calls, state, dialogs, deleted, cache, keyProvider };
}

if (process.argv[1] && new URL(import.meta.url).pathname === process.argv[1]) {
  test('turning off sync saves every page, including Flutter drafts, before deleting server data', async () => {
    const e = await setupDraftDisable();
    const res = await e.rt.turnOff(OWNER);
    assert.equal(res.changed, true, res.error?.stack);
    assert.equal(e.state.localAtDelete.length, 53);
    assert.equal((await e.storage.getDraft(OWNER, id(1))).body, 'body 1');
    const reply = await e.storage.getDraft(OWNER, id(2));
    assert.equal(reply.body, 'flutter reply');
    assert.equal(reply.thread_id, 't1');
    assert.equal((await e.storage.getDraft(OWNER, id(5))).body, 'body 5');
    assert.equal((await e.storage.getDraft(OWNER, id(53))).body, 'body 53');
    assert.equal((await e.storage.getDraft(OWNER, 'composer-web-3')).body, 'body 3');
    assert.deepEqual(e.calls.filter((c) => c.path === '/api/v3/drafts').map((c) => c.query.cursor ?? null), [null, '50']);
    assert.equal(e.rows.size, 0);
    await e.storage.clearSyncedDrafts(OWNER);
    assert.equal((await e.storage.listDrafts(OWNER)).length, 53);
  });

  test('different local edits are preserved alongside the server version', async () => {
    const e = await setupDraftDisable({ count: 4 });
    await e.storage.putDraft(OWNER, { id: 'composer-web-3', kind: 'post', title: '', body: 'my local edit', dirty: true });
    const res = await e.rt.turnOff(OWNER);
    assert.equal(res.changed, true, res.error?.stack);
    assert.equal((await e.storage.getDraft(OWNER, 'composer-web-3')).body, 'my local edit');
    assert.equal((await e.storage.getDraft(OWNER, 'conflict-' + id(3))).body, 'body 3');
  });

  for (const failure of ['failPage', 'failWrite', 'repeatedCursor', 'malformed']) {
    test('turning off sync keeps server data when ' + failure, async () => {
      const e = await setupDraftDisable();
      e.state[failure] = true;
      const res = await e.rt.turnOff(OWNER);
      assert.equal(res.changed, false);
      assert.ok(res.error);
      assert.equal(e.deleted(), false);
      assert.equal(e.rows.size, 53);
      assert.equal(e.state.enabled, true);
    });
  }

  test('undecryptable drafts require a second explicit choice', async () => {
    const e = await setupDraftDisable({ count: 4, undecryptable: true, choices: ['confirm', 'cancel'] });
    assert.deepEqual(await e.rt.turnOff(OWNER), { changed: false, cancelled: true });
    assert.equal(e.deleted(), false);
    assert.equal(e.rows.size, 5);
    assert.equal(e.dialogs[1].kind, 'undecryptable');
    assert.equal(e.dialogs[1].count, 1);
    assert.equal((await e.storage.getDraft(OWNER, id(1))).body, 'body 1');
    assert.equal(await e.storage.getDraft(OWNER, id(99)), null);

    const f = await setupDraftDisable({ count: 4, undecryptable: true, choices: ['confirm', 'force'] });
    assert.equal((await f.rt.turnOff(OWNER)).changed, true);
    assert.equal(f.rows.size, 0);
    assert.equal(f.state.localAtDelete.length, 4);
  });

  test('cancelling the first confirmation changes nothing', async () => {
    const e = await setupDraftDisable({ count: 2, choices: ['cancel'] });
    assert.deepEqual(await e.rt.turnOff(OWNER), { changed: false, cancelled: true });
    assert.equal(e.calls.length, 0);
    assert.equal((await e.storage.listDrafts(OWNER)).length, 0);
  });

  test('a saved Flutter draft opens in the matching composer while sync is off', async () => {
    const e = await setupDraftDisable({ count: 2 });
    assert.equal((await e.rt.turnOff(OWNER)).changed, true);
    e.cache.setBridge(e.rt.bridge);
    let restored;
    const slot = e.cache.open(OWNER, ['post', 'discussion', 'board-1'], (r) => { restored = r; });
    await tick();
    assert.equal(restored?.body, 'body 1');
    await slot.remove();
    await tick();
    const remaining = await e.storage.listDrafts(OWNER);
    assert.equal(remaining.some((d) => d.body === 'body 1'), false);
  });

  let failed = 0;
  for (const { name, fn } of tests) {
    try { await fn(); console.log('ok -', name); }
    catch (error) { failed++; console.error('not ok -', name); console.error(error); }
  }
  if (failed) process.exit(1);
}
