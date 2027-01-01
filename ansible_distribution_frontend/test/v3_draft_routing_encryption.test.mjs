
import assert from 'node:assert/strict';
import { webcrypto } from 'node:crypto';
import { existsSync, readFileSync } from 'node:fs';
import * as api from '../src/api.mjs';
import {
  buildDraftAad, buildDraftAadV03, buildDraftPlaintextV03, padDraftPlaintext,
  createAesGcmDraftCipher, encryptAesGcmJson, toBase64Url, fromBase64Url, unpadDraftPlaintext,
} from '../src/v3_draft_crypto.mjs';
import { createV3DraftsClient } from '../src/v3_drafts_client.mjs';

const tests = [];
const test = (name, fn) => tests.push({ name, fn });
const hex = (b) => Buffer.from(b).toString('hex');
const OWNER = 'did:elix:zalice';
const ID = '6f1c2a9e-3b7d-4c55-9a0e-2d8f4b1c7e10';

function res(status, body) {
  return { ok: status >= 200 && status < 300, status, headers: { get: () => null }, async json() { return body; } };
}

async function fixed(keyBytes = Uint8Array.from({ length: 32 }, (_, i) => i + 1),
  nonce = Uint8Array.from({ length: 12 }, (_, i) => 0xA0 + i), keyId = 'dk_vec_1') {
  const key = await webcrypto.subtle.importKey('raw', keyBytes, { name: 'AES-GCM' }, false, ['encrypt', 'decrypt']);
  const cryptoImpl = {
    subtle: webcrypto.subtle,
    getRandomValues(arr) { arr.set(nonce); return arr; },
    randomUUID: () => webcrypto.randomUUID(),
  };
  const keyProvider = { async getKey() { return { key, keyId }; } };
  const cipher = createAesGcmDraftCipher({ keyProvider, cryptoImpl });
  return { key, cipher, cryptoImpl, keyId };
}

const fixture = JSON.parse(readFileSync(new URL('./fixtures/drafts_v0.3_dart_generated.json', import.meta.url), 'utf8'));

test('Web matches bytes produced by Flutter E2eDraftPayloadCodec for post and reply', async () => {
  for (const v of fixture) {
    const plain = buildDraftPlaintextV03(v.plaintext);
    const bytes = new TextEncoder().encode(JSON.stringify(plain));
    assert.equal(hex(bytes), v.plaintext_hex);
    assert.equal(hex(padDraftPlaintext(bytes)), v.padded_hex);
    assert.equal(hex(buildDraftAadV03({ ownerDid: OWNER, draftId: ID, keyId: 'dk_vec_1', kind: v.kind })), v.aad_hex);
    const { cipher } = await fixed();
    const out = await cipher.encrypt(v.plaintext, { ownerDid: OWNER, draftId: ID, kind: v.kind });
    assert.equal(out.ciphertext, v.envelope.ct);
    assert.equal(out.nonce, v.envelope.nonce);
    const back = await cipher.decrypt({ ciphertext: v.envelope.ct, nonce: v.envelope.nonce, keyId: v.envelope.key_id },
      { ownerDid: OWNER, draftId: ID, kind: v.kind });
    assert.equal(back.body, v.plaintext.body);
    assert.equal(back.board_id, 'hb_general');
  }
});

// Flutter-generated fixture. Copy /workspace/elix-drafts-spec/test-vectors/drafts_v0.3_vectors.json
// here; the test runs automatically once the file is present.
const sharedVectorPath = new URL('./fixtures/drafts_v0.3_vectors.json', import.meta.url);
if (existsSync(sharedVectorPath)) {
  test('shared Flutter vector file is present and readable', async () => {
    const data = JSON.parse(readFileSync(sharedVectorPath, 'utf8'));
    assert.ok(data && typeof data === 'object');
    const { assertSharedDraftVectors, assertRecoveryEnvelopeVector } = await import('./helpers/draft_vectors.mjs');
    const count = await assertSharedDraftVectors(data);
    console.log('  shared Flutter draft vectors matched:', count);
    for (const value of Object.values(data)) {
      if (value && typeof value === 'object' && !Array.isArray(value) && value.envelope?.method === 'recovery_code') {
        await assertRecoveryEnvelopeVector(value);
        console.log('  Recovery Code AES-GCM envelope matched derived-key fixture (Argon2id flow not yet implemented)');
      }
    }
  });
} else {
  console.log('skip - shared Flutter vector file not present (test/fixtures/drafts_v0.3_vectors.json)');
}

test('PUT sends only kind, envelope, account and revision; routing stays encrypted; key_id is in envelope', async () => {
  const { cipher } = await fixed();
  const calls = [];
  let saved = null;
  const client = createV3DraftsClient({
    relayBaseUrl: 'https://elix.cool', cipher,
    fetchImpl: async (url, init) => {
      const body = init.body ? JSON.parse(init.body) : null;
      calls.push({ url, method: init.method, body });
      if (init.method === 'PUT') {
        saved = { id: ID, kind: body.kind, envelope: body.envelope, revision: 1 };
        return res(201, { draft: saved });
      }
      if (url.includes('/api/v3/drafts?')) return res(200, { drafts: [saved], next_cursor: null });
      return res(200, { draft: saved });
    },
  });
  const draft = {
    id: ID, kind: 'reply', board_id: 'secret-board', thread_id: 'secret-thread', parent_post_id: 'secret-parent',
    title: '', body: '回覆', metadata: {}, client_updated_at: '2026-12-30T14:00:00.000Z',
  };
  // First PUT does not require any /api/v3/draft-keys envelope.
  const put = await client.putDraft({ ownerDid: OWNER, draft, baseRevision: 0, deviceId: 'dev-secret' });
  assert.equal(calls.length, 1);
  const sent = calls[0].body;
  assert.deepEqual(Object.keys(sent), ['kind', 'envelope', 'expected_author_did', 'base_revision']);
  assert.deepEqual(Object.keys(sent.envelope), ['v', 'alg', 'key_id', 'nonce', 'ct']);
  assert.equal(sent.envelope.key_id, 'dk_vec_1');
  for (const secret of ['secret-board', 'secret-thread', 'secret-parent', 'dev-secret', '回覆']) {
    assert.equal(JSON.stringify(sent).includes(secret), false, secret);
  }
  assert.equal(put.draft.thread_id, 'secret-thread');
  assert.equal(put.draft.client_updated_at, draft.client_updated_at);
  assert.equal(put.draft.device_id, 'dev-secret');
  assert.equal(put.draft.legacyCiphertext, undefined);

  const update = await client.toWireDraftPayload({ ownerDid: OWNER, draft, baseRevision: 1 });
  assert.deepEqual(Object.keys(update), ['kind', 'envelope', 'expected_author_did']);

  const match = await client.listDrafts({ ownerDid: OWNER, boardId: 'secret-board', threadId: 'secret-thread', limit: 20 });
  assert.equal(match.drafts.length, 1);
  const miss = await client.listDrafts({ ownerDid: OWNER, boardId: 'other', limit: 20 });
  assert.equal(miss.drafts.length, 0);
  for (const c of calls.filter((x) => x.method === 'GET')) {
    assert.equal(c.url.includes('board_id') || c.url.includes('thread_id'), false);
  }
  await assert.rejects(() => client.putDraft({
    ownerDid: OWNER, draft, preBuiltWireBody: { ...sent, board_id: 'secret-board' },
  }), /invalid_draft/);
});

test('legacy phase-1 and intermediate Web ciphertext decrypt, keep routing, and re-encrypt into v0.3', async () => {
  const { key, cipher, cryptoImpl } = await fixed();
  const legacy = await encryptAesGcmJson({
    key, value: { title: 'old', body: 'old body', metadata: {} },
    aad: buildDraftAad({ ownerDid: OWNER, draftId: ID, keyId: 'dk_vec_1' }), cryptoImpl,
  });
  const nonce = new Uint8Array(12).fill(7);
  const mid = await webcrypto.subtle.encrypt(
    { name: 'AES-GCM', iv: nonce, additionalData: buildDraftAadV03({ ownerDid: OWNER, draftId: ID, keyId: 'dk_vec_1', kind: 'post' }) },
    key, padDraftPlaintext(new TextEncoder().encode(JSON.stringify({ title: 'mid', body: 'mid body', metadata: {} }))));
  const client = createV3DraftsClient({ relayBaseUrl: 'https://elix.cool', cipher, fetchImpl: async () => res(404, {}) });
  for (const [ct, n] of [[legacy.ciphertext, legacy.nonce], [toBase64Url(new Uint8Array(mid)), toBase64Url(nonce)]]) {
    const old = await client.fromWireDraft({
      id: ID, kind: 'post', post_type: 'thread', board_id: 'board-old',
      envelope: { v: 1, alg: 'A256GCM', key_id: 'dk_vec_1', nonce: n, ct }, revision: 2,
    }, { ownerDid: OWNER });
    assert.equal(old.decryptError, null);
    assert.equal(old.legacyCiphertext, true);
    assert.equal(old.board_id, 'board-old');
    const next = await client.toWireDraftPayload({ ownerDid: OWNER, draft: old, baseRevision: 2 });
    assert.equal('board_id' in next, false);
    const now = await client.fromWireDraft({ id: ID, kind: 'post', envelope: next.envelope, revision: 3 }, { ownerDid: OWNER });
    assert.equal(now.body, old.body);
    assert.equal(now.board_id, 'board-old');
    assert.equal(now.legacyCiphertext, undefined);
    const raw = await webcrypto.subtle.decrypt(
      { name: 'AES-GCM', iv: fromBase64Url(next.envelope.nonce), additionalData: buildDraftAadV03({ ownerDid: OWNER, draftId: ID, keyId: 'dk_vec_1', kind: 'post' }) },
      key, fromBase64Url(next.envelope.ct));
    assert.equal(JSON.parse(new TextDecoder().decode(unpadDraftPlaintext(new Uint8Array(raw)))).board_id, 'board-old');
  }
});

test('copy never claims the server stores only ciphertext', () => {
  for (const f of ['../src/faq_page.mjs', '../src/v3_draft_sync_runtime.mjs']) {
    const s = readFileSync(new URL(f, import.meta.url), 'utf8');
    assert.equal(s.includes('伺服器只保存密文'), false, f);
    assert.equal(/server stores only ciphertext/i.test(s), false, f);
  }
  assert.ok(api.createV3DraftsClient);
});

let failed = 0;
for (const { name, fn } of tests) {
  try { await fn(); console.log('ok -', name); }
  catch (e) { failed++; console.error('not ok -', name); console.error(e); }
}
if (failed) process.exit(1);

