import assert from 'node:assert/strict';
import { webcrypto } from 'node:crypto';
import { readFileSync } from 'node:fs';

import {
  buildDraftAad,
  buildDraftAadV03,
  createAesGcmDraftCipher,
  createInMemoryDraftKeyProvider,
  createMemoryDraftStorage,
  createV3DraftController,
  createV3DraftsClient,
  encryptAesGcmJson,
  padDraftPlaintext,
  parseDraftSyncSettings,
} from '../src/api.mjs';
import { createDraftSyncRuntime, draftSyncCopy } from '../src/v3_draft_sync_runtime.mjs';

const tests = [];
const test = (name, fn) => tests.push({ name, fn });
const tick = (ms = 20) => new Promise((r) => setTimeout(r, ms));

function jsonResponse(status, body, headers = {}) {
  const map = new Map(Object.entries(headers).map(([k, v]) => [k.toLowerCase(), String(v)]));
  return {
    ok: status >= 200 && status < 300,
    status,
    headers: { get: (k) => map.get(k.toLowerCase()) ?? null },
    async json() { return body; },
  };
}

function memoryLocalStorage() {
  const m = new Map();
  return {
    getItem: (k) => (m.has(k) ? m.get(k) : null),
    setItem: (k, v) => m.set(k, String(v)),
    removeItem: (k) => m.delete(k),
  };
}

// Fake relay implementing drafts + draft-sync semantics from v0.3 §4.
function fakeRelay({ configured = false, enabled = false, missing = false } = {}) {
  const calls = [];
  const drafts = new Map();
  const state = { configured, enabled };
  const fetchImpl = async (url, init = {}) => {
    const u = new URL(url, 'https://elix.cool');
    const method = init.method ?? 'GET';
    const body = init.body ? JSON.parse(init.body) : null;
    calls.push({ method, path: u.pathname, body });
    if (missing) return jsonResponse(404, { error: 'not_found' });
    if (u.pathname === '/api/v3/draft-sync') {
      if (method === 'GET') {
        return jsonResponse(200, state.configured
          ? { configured: true, enabled: state.enabled, consented_at: 'x', consent_version: 'v1', updated_at: 'x' }
          : { configured: false, enabled: false });
      }
      if (method === 'PUT') {
        if (body.only_if_unset && state.configured) {
          return jsonResponse(200, { configured: true, enabled: state.enabled, updated_at: 'x' });
        }
        state.configured = true;
        state.enabled = body.enabled === true;
        if (!state.enabled) drafts.clear();
        return jsonResponse(200, { configured: true, enabled: state.enabled, updated_at: 'x' });
      }
    }
    if (u.pathname === '/api/v3/drafts' && method === 'GET') {
      return jsonResponse(200, { drafts: [...drafts.values()] });
    }
    const m = u.pathname.match(/^\/api\/v3\/drafts\/([^/]+)$/);
    if (m) {
      const id = decodeURIComponent(m[1]);
      if (method === 'PUT') {
        if (!state.enabled) return jsonResponse(403, { error: 'draft_sync_not_enabled' });
        const prev = drafts.get(id);
        const revision = (prev?.revision ?? 0) + 1;
        const row = { id, kind: body.kind, post_type: body.post_type, envelope: body.envelope, revision };
        drafts.set(id, row);
        return jsonResponse(200, { draft: row });
      }
      if (method === 'GET') {
        const row = drafts.get(id);
        return row ? jsonResponse(200, { draft: row }) : jsonResponse(404, { error: 'draft_not_found' });
      }
      if (method === 'DELETE') {
        drafts.delete(id);
        return jsonResponse(200, {});
      }
    }
    return jsonResponse(404, { error: 'not_found' });
  };
  return { calls, drafts, state, fetchImpl };
}

const OWNER = 'did:elix:alice';

function runtimeFor(relay, { keyProvider, confirm = true, storage } = {}) {
  const draftStorage = storage ?? createMemoryDraftStorage({ cryptoImpl: webcrypto });
  const rt = createDraftSyncRuntime({
    relayBaseUrl: 'https://elix.cool',
    fetchImpl: relay.fetchImpl,
    draftStorage,
    keyProvider,
    localStorageLike: memoryLocalStorage(),
    cryptoImpl: webcrypto,
    dialogImpl: async ({ kind }) => confirm ? (kind === 'initial' ? 'confirm' : 'force') : 'cancel',
    debounceMs: 1,
  });
  return { rt, draftStorage };
}

test('parseDraftSyncSettings matches Flutter unset detection', () => {
  assert.equal(parseDraftSyncSettings({ configured: false, enabled: false }).unset, true);
  assert.equal(parseDraftSyncSettings({ enabled: null }).unset, true);
  assert.equal(parseDraftSyncSettings({ enabled: false }).unset, true);
  const off = parseDraftSyncSettings({ configured: true, enabled: false, updated_at: 'x' });
  assert.equal(off.unset, false);
  assert.equal(off.enabled, false);
  assert.equal(parseDraftSyncSettings({ enabled: false, consented_at: 'x' }).unset, false);
  assert.equal(parseDraftSyncSettings({ enabled: true }).enabled, true);
});

test('never-configured account is auto-enabled with only_if_unset and syncs encrypted by default', async () => {
  const relay = fakeRelay();
  const { rt, draftStorage } = runtimeFor(relay);
  const slot = {};
  const id = 'composer-home';
  await draftStorage.putDraft(OWNER, { id, kind: 'home', title: '', body: '秘密草稿', metadata: {}, dirty: true });
  rt.bridge.onOpen(slot, OWNER, ['home'], id, () => {});
  await tick();
  rt.bridge.onSaved(slot, OWNER, id);
  await tick(30);
  const put = relay.calls.find((c) => c.method === 'PUT' && c.path === '/api/v3/draft-sync');
  assert.ok(put, 'auto-enable PUT sent');
  assert.equal(put.body.enabled, true);
  assert.equal(put.body.only_if_unset, true);
  assert.equal(relay.state.enabled, true);
  const uploads = relay.calls.filter((c) => c.method === 'PUT' && c.path.startsWith('/api/v3/drafts/'));
  assert.ok(uploads.length >= 1);
  assert.ok(uploads[0].body.envelope?.ct, 'upload carries ciphertext envelope');
  assert.ok(!JSON.stringify(uploads[0].body).includes('秘密草稿'), 'never uploads plaintext');
  assert.equal(rt.bridge.statusFor(slot), 'synced');
});

test('account that explicitly turned sync off stays off and nothing is uploaded', async () => {
  const relay = fakeRelay({ configured: true, enabled: false });
  const { rt, draftStorage } = runtimeFor(relay);
  const slot = {};
  await draftStorage.putDraft(OWNER, { id: 'composer-home', kind: 'home', title: '', body: 'local', metadata: {}, dirty: true });
  rt.bridge.onOpen(slot, OWNER, ['home'], 'composer-home', () => {});
  rt.bridge.onSaved(slot);
  await tick(30);
  assert.equal(relay.calls.some((c) => c.method === 'PUT' && c.path === '/api/v3/draft-sync'), false);
  assert.equal(relay.calls.some((c) => c.path.startsWith('/api/v3/drafts')), false);
  assert.equal(rt.bridge.statusFor(slot), 'syncOff');
  assert.ok(await draftStorage.getDraft(OWNER, 'composer-home'), 'local encrypted copy kept');
});

test('missing draft-sync endpoint (404) fails closed: local only, no upload', async () => {
  const relay = fakeRelay({ missing: true });
  const { rt, draftStorage } = runtimeFor(relay);
  const slot = {};
  await draftStorage.putDraft(OWNER, { id: 'composer-home', kind: 'home', title: '', body: 'local', metadata: {}, dirty: true });
  rt.bridge.onOpen(slot, OWNER, ['home'], 'composer-home', () => {});
  rt.bridge.onSaved(slot);
  await tick(30);
  assert.equal(relay.calls.some((c) => c.method === 'PUT' && c.path.startsWith('/api/v3/drafts')), false);
  assert.equal(rt.bridge.statusFor(slot), 'syncUnavailable');
});

test('turn off requires confirmation, deletes server ciphertext + envelopes, keeps local copy', async () => {
  const relay = fakeRelay({ configured: true, enabled: true });
  const storage = createMemoryDraftStorage({ cryptoImpl: webcrypto });
  const { rt } = runtimeFor(relay, { confirm: false, storage });
  assert.deepEqual(await rt.turnOff(OWNER), { changed: false, cancelled: true });
  assert.equal(relay.calls.some((c) => c.method === 'PUT'), false);

  const { rt: rt2 } = runtimeFor(relay, { confirm: true, storage });
  await storage.putDraft(OWNER, { id: 'composer-home', kind: 'home', title: '', body: 'keep me', metadata: {}, dirty: false });
  const res = await rt2.turnOff(OWNER);
  assert.equal(res.changed, true);
  const put = relay.calls.find((c) => c.method === 'PUT' && c.path === '/api/v3/draft-sync');
  assert.equal(put.body.enabled, false);
  assert.equal(put.body.delete_envelopes, true);
  assert.equal(relay.state.enabled, false);
  assert.equal((await storage.getDraft(OWNER, 'composer-home')).body, 'keep me');

  const on = await rt2.turnOn(OWNER);
  assert.equal(on.enabled, true);
});

test('locked device keeps encrypted local copy and never uploads', async () => {
  const relay = fakeRelay({ configured: true, enabled: true });
  const lockedProvider = { async getKey() { return null; } };
  const { rt, draftStorage } = runtimeFor(relay, { keyProvider: lockedProvider });
  const slot = {};
  await draftStorage.putDraft(OWNER, { id: 'composer-home', kind: 'home', title: '', body: 'locked text', metadata: {}, dirty: true });
  rt.bridge.onOpen(slot, OWNER, ['home'], 'composer-home', () => {});
  rt.bridge.onSaved(slot);
  await tick(30);
  assert.equal(relay.calls.some((c) => c.method === 'PUT' && c.path.startsWith('/api/v3/drafts')), false);
  assert.equal(rt.bridge.statusFor(slot), 'locked');
  assert.equal((await draftStorage.getDraft(OWNER, 'composer-home')).body, 'locked text');
  const unlock = await rt.unlock(OWNER);
  assert.equal(unlock.ok, false, 'PRF unlock still stubbed');
});

test('controller: default sync on uploads; locked key provider blocks upload; disabled sync blocks upload', async () => {
  const keyProvider = createInMemoryDraftKeyProvider({ cryptoImpl: webcrypto });
  const cipher = createAesGcmDraftCipher({ keyProvider, cryptoImpl: webcrypto });
  let puts = 0;
  const client = createV3DraftsClient({
    relayBaseUrl: 'https://elix.cool', cipher,
    fetchImpl: async (_url, init) => {
      puts += 1;
      const body = JSON.parse(init.body);
      return jsonResponse(200, { draft: { id: '33333333-3333-4333-8333-333333333333', kind: body.kind, envelope: body.envelope, revision: 1 } });
    },
  });
  const mk = (extra) => createV3DraftController({
    ownerDid: OWNER, draftsClient: client, storage: createMemoryDraftStorage({ cryptoImpl: webcrypto }),
    cryptoImpl: webcrypto, BroadcastChannelCtor: null, locksApi: null, ...extra,
  });
  let c = mk({ keyProvider });
  await c.openDraft({ id: '33333333-3333-4333-8333-333333333333', body: 'hello' });
  await c.syncNow();
  assert.equal(puts, 1, 'default on uploads');

  c = mk({ keyProvider: { async getKey() { return null; } } });
  await c.openDraft({ id: '33333333-3333-4333-8333-333333333333', body: 'hello' });
  await c.syncNow();
  assert.equal(puts, 1);
  assert.equal(c.getSnapshot().state, 'locked');

  c = mk({ keyProvider });
  c.setSyncEnabled(false);
  await c.openDraft({ id: '33333333-3333-4333-8333-333333333333', body: 'hello' });
  await c.syncNow();
  assert.equal(puts, 1);
});

test('AAD matches v0.3 §2.2 byte-for-byte (NUL separators, kind suffix) and padding buckets', async () => {
  const aad = buildDraftAadV03({ ownerDid: 'did:elix:alice', draftId: 'ABCDEF00-0000-4000-8000-000000000001', keyId: 'dk_1', kind: 'reply' });
  const expected = 'elix:composer-draft:v1\u0000did:elix:alice\u0000abcdef00-0000-4000-8000-000000000001\u0000dk_1\u0000reply';
  assert.equal(Buffer.from(aad).toString('utf8'), expected);
  assert.equal(padDraftPlaintext(new TextEncoder().encode('{}')).byteLength, 1024);
  assert.equal(padDraftPlaintext(new Uint8Array(1021)).byteLength, 4096);
});

test('legacy phase-1 Web ciphertext still decrypts via old-AAD fallback and is flagged for re-encryption', async () => {
  const keyProvider = createInMemoryDraftKeyProvider({ cryptoImpl: webcrypto });
  const cipher = createAesGcmDraftCipher({ keyProvider, cryptoImpl: webcrypto });
  const draftId = '6f1c2a9e-3b7d-4c55-9a0e-2d8f4b1c7e10';
  const rec = await keyProvider.getKey(OWNER);
  const legacy = await encryptAesGcmJson({
    key: rec.key,
    value: { title: 't', body: 'legacy body', metadata: {} },
    aad: buildDraftAad({ ownerDid: OWNER, draftId, keyId: rec.keyId }),
    cryptoImpl: webcrypto,
  });
  const out = await cipher.decrypt({ ...legacy, keyId: rec.keyId }, { ownerDid: OWNER, draftId, kind: 'post' });
  assert.equal(out.body, 'legacy body');
  assert.equal(out.legacyCiphertext, true);

  const fresh = await cipher.encrypt({ title: 't', body: 'new', metadata: {} }, { ownerDid: OWNER, draftId, kind: 'post' });
  const back = await cipher.decrypt(fresh, { ownerDid: OWNER, draftId, kind: 'post' });
  assert.equal(back.body, 'new');
  assert.equal(back.legacyCiphertext, undefined);
  await assert.rejects(() => cipher.decrypt(fresh, { ownerDid: OWNER, draftId, kind: 'reply' }), 'kind is bound in AAD');
});

test('copy: FAQ says drafts sync end-to-end encrypted by default; settings copy offers turn off; legal pages untouched', () => {
  const faq = readFileSync(new URL('../src/faq_page.mjs', import.meta.url), 'utf8');
  assert.ok(faq.includes('登入後，草稿的內容和所在的看板或討論串預設會以端對端加密同步到你的帳號'));
  assert.ok(faq.includes('your draft content and the board or thread it belongs to sync end-to-end encrypted to your account by default'));
  assert.ok(!faq.includes('草稿、私密內容與身分相關資料預設留在你的載具上'));
  assert.ok(!faq.includes('Drafts, private content, and identity-related data stay on your device by default'));
  const zh = draftSyncCopy('zh-TW');
  const en = draftSyncCopy('en');
  assert.ok(zh.settingBody.includes('預設') && zh.turnOff === '關閉同步');
  assert.ok(en.settingBody.toLowerCase().includes('by default') && en.turnOff === 'Turn off sync');
  assert.equal(zh.locked, '需要 Recovery Code 才能讀取其他裝置的草稿');
});

let failed = 0;
for (const { name, fn } of tests) {
  try { await fn(); console.log('ok -', name); }
  catch (error) { failed += 1; console.error('not ok -', name); console.error(error); }
}
if (failed) process.exit(1);
