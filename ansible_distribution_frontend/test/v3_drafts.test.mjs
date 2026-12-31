import assert from 'node:assert/strict';
import { webcrypto } from 'node:crypto';
import { createServer as createHttpServer } from 'node:http';

import { createFrontendServer } from '../server.mjs';
import {
  AUTOSAVE_TIMINGS,
  DRAFT_LIMITS,
  DRAFT_STATES,
  DraftCryptoError,
  buildGuestOwnerId,
  createAesGcmDraftCipher,
  createInMemoryDraftKeyProvider,
  createMemoryDraftStorage,
  createPublicationIdentity,
  createPasskeySignedThread,
  createStubDraftKeyProvider,
  createV3DraftController,
  createV3DraftsClient,
  draftContentEqual,
  draftStatusCopy,
  mapDraftErrorToUi,
  measureDraftSize,
  renderDraftConflictDialog,
  renderDraftStatusBar,
  renderLogoutDraftDialog,
  writeV3Content,
} from '../src/api.mjs';

const tests = [];
function test(name, fn) { tests.push({ name, fn }); }

function jsonResponse(status, body, headers = {}) {
  const map = new Map(Object.entries(headers).map(([k, v]) => [k.toLowerCase(), String(v)]));
  return {
    ok: status >= 200 && status < 300,
    status,
    headers: { get: (k) => map.get(k.toLowerCase()) ?? null },
    async json() { return body; },
  };
}

// 1. E2EE DraftCipher: AES-256-GCM, 12-byte nonce, AAD with key_id (no revision), unknown metadata preserved
test('DraftCipher encrypts/decrypts with AES-256-GCM, preserves unknown metadata, and enforces AAD', async () => {
  const keyProvider = createInMemoryDraftKeyProvider({ cryptoImpl: webcrypto });
  const cipher = createAesGcmDraftCipher({ keyProvider, cryptoImpl: webcrypto });
  const draftId = '6f1c2a9e-3b7d-4c55-9a0e-2d8f4b1c7e10';
  const ownerDid = 'did:elix:alice';

  const enc1 = await cipher.encrypt(
    { title: 'Hello', body: 'Secret body', metadata: { flutter_tag: 'v3', nested: { ok: true } } },
    { ownerDid, draftId },
  );
  const enc2 = await cipher.encrypt(
    { title: 'Hello', body: 'Secret body', metadata: { flutter_tag: 'v3', nested: { ok: true } } },
    { ownerDid, draftId },
  );
  assert.equal(enc1.alg, 'A256GCM');
  assert.notEqual(enc1.nonce, enc2.nonce, 'random 12-byte nonce must differ per encryption');
  assert.ok(!enc1.ciphertext.includes('Secret body'));

  const plain = await cipher.decrypt(enc1, { ownerDid, draftId });
  assert.equal(plain.title, 'Hello');
  assert.equal(plain.body, 'Secret body');
  assert.deepEqual(plain.metadata, { flutter_tag: 'v3', nested: { ok: true } });

  // Wrong ownerDid or draftId must fail AEAD authentication
  await assert.rejects(() => cipher.decrypt(enc1, { ownerDid: 'did:elix:bob', draftId }), DraftCryptoError);
  await assert.rejects(() => cipher.decrypt(enc1, { ownerDid, draftId: '00000000-0000-4000-8000-000000000000' }), DraftCryptoError);

  // Locked key provider -> draft_key_locked -> locked state
  keyProvider.setLocked(ownerDid, true);
  await assert.rejects(
    () => cipher.decrypt(enc1, { ownerDid, draftId }),
    (err) => err.code === 'draft_key_locked' && mapDraftErrorToUi(err).state === DRAFT_STATES.locked,
  );

  // Reset DK -> undecryptable_key_mismatch -> undecryptable state
  await keyProvider.resetDraftKey(ownerDid);
  await assert.rejects(
    () => cipher.decrypt(enc1, { ownerDid, draftId }),
    (err) => err.code === 'undecryptable_key_mismatch' && mapDraftErrorToUi(err).state === DRAFT_STATES.undecryptable,
  );
});

// 2. Local encrypted storage: no plaintext stored, account isolation, guest migration, write-failure localPersisted=false
test('MemoryDraftStorage encrypts at rest, isolates accounts, and migrates guest drafts on consent', async () => {
  const storage = createMemoryDraftStorage({ cryptoImpl: webcrypto });
  const id = '11111111-1111-4111-8111-111111111111';
  await storage.putDraft('did:elix:alice', {
    id, kind: 'post', post_type: 'thread', title: 'Private Title', body: 'Private Body', metadata: { keep: 1 },
  });

  const raw = storage._inspectRawDraft('did:elix:alice', id);
  assert.ok(raw.ciphertext && raw.nonce);
  assert.equal('title' in raw, false);
  assert.equal('body' in raw, false);

  assert.equal(await storage.getDraft('did:elix:bob', id), null);
  const loaded = await storage.getDraft('did:elix:alice', id);
  assert.equal(loaded.title, 'Private Title');
  assert.deepEqual(loaded.metadata, { keep: 1 });

  // Guest namespace & explicit migration
  const guestId = buildGuestOwnerId(webcrypto);
  await storage.putDraft(guestId, { id, kind: 'post', post_type: 'note', title: 'Guest', body: 'Note' });
  const migrated = await storage.migrateGuestDrafts(guestId, 'did:elix:bob');
  assert.deepEqual(migrated, [id]);
  assert.equal((await storage.listDrafts(guestId)).length, 0);
  assert.equal((await storage.getDraft('did:elix:bob', id)).title, 'Guest');
});

// 3. Size measurement (TextEncoder UTF-8 bytes + Unicode code points, 90% warning, 256 KiB / 50k limit)
test('measureDraftSize enforces 256 KiB UTF-8 byte limit and 50,000 code points with 90% warning', () => {
  const ok = measureDraftSize({ title: 'hi', body: 'hello', metadata: {} });
  assert.equal(ok.valid, true);
  assert.equal(ok.warnAt90, false);

  const nearLimit = measureDraftSize({ title: '', body: 'a'.repeat(45_500), metadata: {} });
  assert.equal(nearLimit.valid, true);
  assert.equal(nearLimit.warnAt90, true);

  const tooManyChars = measureDraftSize({ title: '', body: '中'.repeat(50_001), metadata: {} });
  assert.equal(tooManyChars.valid, false);
  assert.equal(tooManyChars.exceedsBody, true);

  const tooLargeBytes = measureDraftSize({ title: '', body: 'x'.repeat(10) }, 'x'.repeat(DRAFT_LIMITS.maxRequestBytes + 1));
  assert.equal(tooLargeBytes.valid, false);
  assert.equal(tooLargeBytes.exceedsBytes, true);

  // Content equality ignores JSON key order
  assert.equal(
    draftContentEqual(
      { kind: 'post', post_type: 'thread', title: 'T', body: 'B', metadata: { b: 2, a: 1 } },
      { kind: 'post', post_type: 'thread', title: 'T', body: 'B', metadata: { a: 1, b: 2 } },
    ),
    true,
  );
});

// 4. API client: E2EE PUT, client-side list summary decryption, DELETE expected_author_did in JSON body
test('V3DraftsClient sends E2EE envelope, decrypts list summaries, and sends DELETE expected_author_did in JSON body', async () => {
  const keyProvider = createInMemoryDraftKeyProvider({ cryptoImpl: webcrypto });
  const cipher = createAesGcmDraftCipher({ keyProvider, cryptoImpl: webcrypto });
  const calls = [];
  let savedEnvelope = null;

  const client = createV3DraftsClient({
    relayBaseUrl: 'https://elix.cool',
    cipher,
    fetchImpl: async (url, init) => {
      const body = init.body ? JSON.parse(init.body) : null;
      calls.push({ url, method: init.method, headers: init.headers, body, keepalive: init.keepalive });
      if (init.method === 'PUT') {
        savedEnvelope = body.envelope;
        return jsonResponse(201, {
          draft: {
            id: '22222222-2222-4222-8222-222222222222',
            kind: body.kind,
            post_type: body.post_type,
            board_id: body.board_id,
            envelope: savedEnvelope,
            revision: 1,
            updated_at: '2026-12-30T15:00:00Z',
            expires_at: '2027-01-29T15:00:00Z',
          },
        }, { ETag: '"1"', 'Cache-Control': 'private, no-store' });
      }
      if (init.method === 'GET' && url.includes('/api/v3/drafts?')) {
        return jsonResponse(200, {
          drafts: [{
            id: '22222222-2222-4222-8222-222222222222',
            kind: 'post',
            post_type: 'thread',
            board_id: 'general',
            envelope: savedEnvelope,
            revision: 1,
            updated_at: '2026-12-30T15:00:00Z',
            expires_at: '2027-01-29T15:00:00Z',
          }],
          next_cursor: null,
        });
      }
      if (init.method === 'DELETE') {
        return jsonResponse(204, null);
      }
      return jsonResponse(404, { error: 'draft_not_found' });
    },
  });

  const putRes = await client.putDraft({
    ownerDid: 'did:elix:alice',
    draft: {
      id: '22222222-2222-4222-8222-222222222222',
      kind: 'post',
      post_type: 'thread',
      board_id: 'general',
      title: 'My E2EE Draft',
      body: '長'.repeat(250),
      metadata: { custom_key: 'preserved' },
    },
    baseRevision: 0,
  });
  assert.equal(putRes.status, 201);
  assert.equal(putRes.etag, '"1"');
  assert.equal(calls[0].headers['x-ansible-protocol'], '3');
  assert.equal(calls[0].body.expected_author_did, 'did:elix:alice');
  assert.ok(calls[0].body.envelope.ct && calls[0].body.envelope.nonce && calls[0].body.envelope.key_id);
  assert.equal('title' in calls[0].body, false);

  const listRes = await client.listDrafts({ ownerDid: 'did:elix:alice', limit: 20 });
  assert.equal(listRes.drafts.length, 1);
  assert.equal(listRes.drafts[0].title, 'My E2EE Draft');
  assert.equal([...listRes.drafts[0].body_excerpt].length, 200);

  const delRes = await client.deleteDraft({
    ownerDid: 'did:elix:alice',
    draftId: '22222222-2222-4222-8222-222222222222',
    revision: 1,
  });
  assert.equal(delRes.deleted, true);
  assert.equal(calls[2].headers['If-Match'], '"1"');
  assert.equal(calls[2].body.expected_author_did, 'did:elix:alice');
  assert.equal(calls[2].url.includes('did:elix'), false, 'author DID must not appear in DELETE URL');
});

// 5. Error -> UI mapping (§6.3 + 403 invalid_origin + 429 fallback)
test('mapDraftErrorToUi covers §6.3 table and Backend 403 invalid_origin', () => {
  const originErr = mapDraftErrorToUi({ status: 403, code: 'invalid_origin' });
  assert.equal(originErr.state, DRAFT_STATES.saveFailed);
  assert.equal(originErr.retryable, false);
  assert.equal(originErr.keepLocal, true);

  const authErr = mapDraftErrorToUi({ status: 401, code: 'invalid_hosted_session' });
  assert.equal(authErr.state, DRAFT_STATES.authRequired);

  const conflictErr = mapDraftErrorToUi({ status: 409, code: 'draft_revision_conflict', body: { draft: { id: 'x', revision: 5 } } });
  assert.equal(conflictErr.state, DRAFT_STATES.conflict);

  const rateNoHeader = mapDraftErrorToUi({ status: 429, code: 'rate_limited', headers: {} });
  assert.equal(rateNoHeader.retryable, true);
  assert.equal(rateNoHeader.retryAfterMs, null);

  const accountChanged = mapDraftErrorToUi({ status: 409, code: 'account_changed' });
  assert.equal(accountChanged.hideContent, true);
  assert.equal(accountChanged.stopSync, true);
});

// 6. Controller: IME guard, single in-flight PUT with stale localVersion guard, keepalive flush, conflict keep_both
test('Controller handles IME composition guard, single in-flight PUT, keepalive flush, and conflict resolution', async () => {
  const keyProvider = createInMemoryDraftKeyProvider({ cryptoImpl: webcrypto });
  const cipher = createAesGcmDraftCipher({ keyProvider, cryptoImpl: webcrypto });
  const storage = createMemoryDraftStorage({ cryptoImpl: webcrypto });
  let putCount = 0;
  let lastKeepalive = false;
  let failConflictNext = false;
  let resolveSlowPut = null;

  const client = createV3DraftsClient({
    relayBaseUrl: 'https://elix.cool',
    cipher,
    fetchImpl: async (_url, init) => {
      const body = JSON.parse(init.body);
      putCount += 1;
      lastKeepalive = Boolean(init.keepalive);
      if (failConflictNext) {
        failConflictNext = false;
        const serverEnc = await cipher.encrypt(
          { title: 'Server Title', body: 'Server Body', metadata: {} },
          { ownerDid: 'did:elix:alice', draftId: '33333333-3333-4333-8333-333333333333' },
        );
        return jsonResponse(409, {
          error: 'draft_revision_conflict',
          draft: {
            id: '33333333-3333-4333-8333-333333333333',
            kind: 'post',
            post_type: 'thread',
            envelope: { v: 1, alg: serverEnc.alg, key_id: serverEnc.keyId, nonce: serverEnc.nonce, ct: serverEnc.ciphertext },
            revision: 7,
          },
        });
      }
      if (resolveSlowPut) {
        await new Promise((r) => { const fn = resolveSlowPut; resolveSlowPut = null; fn(r); });
      }
      return jsonResponse(200, {
        draft: {
          id: '33333333-3333-4333-8333-333333333333',
          kind: body.kind,
          post_type: body.post_type,
          envelope: body.envelope,
          revision: (body.base_revision || 0) + 1,
        },
      }, { ETag: `"${(body.base_revision || 0) + 1}"` });
    },
  });

  const controller = createV3DraftController({
    ownerDid: 'did:elix:alice',
    draftsClient: client,
    storage,
    keyProvider,
    cryptoImpl: webcrypto,
    timings: { localDebounceMs: 10, serverDebounceMs: 25, serverMaxWaitMs: 60 },
  });

  await controller.openDraft({ id: '33333333-3333-4333-8333-333333333333', kind: 'post', postType: 'thread' });

  // Blank new draft must NOT create a server draft
  await controller.syncNow();
  assert.equal(putCount, 0);

  // IME composing must suppress server PUT
  controller.setComposing(true);
  controller.updateDraft({ title: '注音', body: '組字中' });
  await new Promise((r) => setTimeout(r, 50));
  assert.equal(putCount, 0, 'no PUT during IME composition');

  // Flush uses fetch keepalive: true
  controller.setComposing(false);
  await controller.flush({ keepalive: true });
  assert.equal(putCount, 1);
  assert.equal(lastKeepalive, true);
  assert.equal(controller.getSnapshot().state, DRAFT_STATES.saved);

  // Single in-flight PUT with stale localVersion guard
  let finishSlow;
  resolveSlowPut = (r) => { finishSlow = r; };
  controller.updateDraft({ body: 'v2 edit' });
  const inFlight = controller.syncNow();
  await new Promise((r) => setTimeout(r, 10));
  controller.updateDraft({ body: 'v3 newer edit while in flight' });
  finishSlow();
  await inFlight;
  assert.equal(controller.getSnapshot().draft.body, 'v3 newer edit while in flight');
  assert.equal(controller.getSnapshot().state, DRAFT_STATES.editing);
  await controller.syncNow();
  assert.equal(controller.getSnapshot().state, DRAFT_STATES.saved);

  // Conflict 409 -> keep_both (default) saves local under new UUID
  failConflictNext = true;
  controller.updateDraft({ body: 'conflicting local edit' });
  await controller.syncNow();
  assert.equal(controller.getSnapshot().state, DRAFT_STATES.conflict);
  assert.equal(controller.getSnapshot().conflict.serverDraft.title, 'Server Title');
  const html = renderDraftConflictDialog(controller.getSnapshot().conflict, 'zh-TW');
  assert.match(html, /兩份都保留/);

  const resolved = await controller.resolveConflict('keep_both');
  assert.equal(resolved.state, DRAFT_STATES.saved);
  assert.notEqual(resolved.draft.id, '33333333-3333-4333-8333-333333333333');
  controller.destroy();
});

// 7. Multi-tab Web Locks + BroadcastChannel (no content leaked!)
test('Controller enforces Web Locks read-only mode and BroadcastChannel sends no draft content', async () => {
  const storage = createMemoryDraftStorage({ cryptoImpl: webcrypto });
  const posted = [];
  class FakeBroadcastChannel {
    constructor(name) { this.name = name; }
    postMessage(msg) { posted.push(msg); }
    close() {}
  }
  const fakeLocks = {
    async request(_name, opts, cb) {
      if (opts?.ifAvailable) return cb(null); // lock held by another tab
      return cb({ name: _name });
    },
  };

  const controller = createV3DraftController({
    ownerDid: 'did:elix:alice',
    storage,
    cryptoImpl: webcrypto,
    locksApi: fakeLocks,
    BroadcastChannelCtor: FakeBroadcastChannel,
  });

  const snap = await controller.openDraft({ id: '44444444-4444-4444-8444-444444444444', title: 'Secret', body: 'Top secret body' });
  assert.equal(snap.readOnlyLock, true);
  assert.match(renderDraftStatusBar(snap, 'zh-TW'), /唯讀/);

  await controller.takeOverEditLock();
  assert.equal(controller.getSnapshot().readOnlyLock, false);
  await controller.discardDraft();
  assert.equal(posted.length, 1);
  assert.equal(posted[0].type, 'deleted');
  assert.equal('body' in posted[0], false);
  assert.equal('title' in posted[0], false);
  controller.destroy();
});

// 8. Logout protection: flush <= 3s, 3 choices, keep_encrypted retains encrypted copy & DK
test('Controller logout protection flushes and preserves encrypted copy + DK on keep_encrypted', async () => {
  const keyProvider = createInMemoryDraftKeyProvider({ cryptoImpl: webcrypto });
  const cipher = createAesGcmDraftCipher({ keyProvider, cryptoImpl: webcrypto });
  const storage = createMemoryDraftStorage({ cryptoImpl: webcrypto });
  const offlineClient = createV3DraftsClient({
    relayBaseUrl: 'https://elix.cool',
    cipher,
    fetchImpl: async () => { throw new TypeError('Failed to fetch'); },
  });

  const controller = createV3DraftController({
    ownerDid: 'did:elix:alice',
    draftsClient: offlineClient,
    storage,
    keyProvider,
    cryptoImpl: webcrypto,
    timings: { localDebounceMs: 5, serverDebounceMs: 50, logoutFlushTimeoutMs: 50 },
  });

  await controller.openDraft({ id: '55555555-5555-4555-8555-555555555555', title: 'Unsynced', body: 'Important' });
  controller.updateDraft({ body: 'Important unsynced edit' });

  const prompt = await controller.prepareLogout('did:elix:alice', { timeoutMs: 50 });
  assert.equal(prompt.needsChoice, true);
  assert.deepEqual(prompt.choices, ['cancel', 'keep_encrypted', 'discard']);
  assert.match(renderLogoutDraftDialog(prompt, 'zh-TW'), /保留加密副本/);

  const cancelRes = await controller.completeLogout('did:elix:alice', 'cancel');
  assert.equal(cancelRes.proceed, false);

  const keepRes = await controller.completeLogout('did:elix:alice', 'keep_encrypted');
  assert.equal(keepRes.proceed, true);
  assert.equal(storage._hasKey('did:elix:alice'), true, 'DK must be kept on keep_encrypted');
  const retained = await storage.getDraft('did:elix:alice', '55555555-5555-4555-8555-555555555555');
  assert.equal(retained.body, 'Important unsynced edit');
  assert.equal(await storage.getDraft('did:elix:bob', '55555555-5555-4555-8555-555555555555'), null);
  controller.destroy();
});

// 9. Idempotent Publish: same Idempotency-Key across retries, draft_conflict:true keeps draft, 72h expiry
test('Controller idempotent publish reuses Idempotency-Key on retries, respects draft_conflict:true, and blocks >72h resend', async () => {
  const storage = createMemoryDraftStorage({ cryptoImpl: webcrypto });
  const publishCalls = [];
  let failTimes = 2;
  let currentTime = Date.parse('2026-12-30T12:00:00Z');

  const controller = createV3DraftController({
    ownerDid: 'did:elix:alice',
    storage,
    cryptoImpl: webcrypto,
    now: () => currentTime,
    timings: { baseRetryDelayMs: 5, maxRetryDelayMs: 10, publishMaxAutoRetries: 3 },
    publishFn: async (opts) => {
      publishCalls.push(opts);
      if (failTimes > 0) {
        failTimes -= 1;
        const err = new Error('idempotency_in_progress');
        err.status = 409;
        err.code = 'idempotency_in_progress';
        err.headers = { retryAfter: '0' };
        throw err;
      }
      return {
        status: 201,
        body: { accepted: true, entity_id: 'e_123', draft_deleted: false, draft_conflict: true },
        headers: { idempotencyReplayed: 'true' },
      };
    },
  });

  await controller.openDraft({
    id: '66666666-6666-4666-8666-666666666666',
    kind: 'post',
    postType: 'thread',
    title: 'Publish me',
    body: 'Body text',
    baseRevision: 4,
    dirty: false,
  });

  const outcome = await controller.publish({
    entityType: 'thread',
    payload: { boardId: 'general', title: 'Publish me', content: 'Body text' },
  });
  assert.equal(outcome.ok, true);
  assert.equal(outcome.idempotencyReplayed, true);
  assert.equal(outcome.draftConflictKept, true);
  assert.equal(publishCalls.length, 3);
  assert.equal(publishCalls[0].idempotencyKey, publishCalls[1].idempotencyKey);
  assert.equal(publishCalls[1].idempotencyKey, publishCalls[2].idempotencyKey);
  assert.equal(publishCalls[0].draftRevision, 4);
  assert.equal(publishCalls[0].expectedAuthorDid, 'did:elix:alice');

  // 72h expiry guard on publishUnknown
  const controller72 = createV3DraftController({
    ownerDid: 'did:elix:alice',
    storage,
    cryptoImpl: webcrypto,
    now: () => currentTime,
    timings: { baseRetryDelayMs: 1, maxRetryDelayMs: 2, publishMaxAutoRetries: 0 },
    publishFn: async () => { throw new TypeError('network down'); },
  });
  await controller72.openDraft({ id: '77777777-7777-4777-8777-777777777777', title: 'Old', body: 'Wait' });
  const firstFail = await controller72.publish({ entityType: 'thread', payload: { title: 'Old', content: 'Wait' } });
  assert.equal(firstFail.state, DRAFT_STATES.publishUnknown);

  currentTime += DRAFT_LIMITS.idempotencyTtlMs + 1000;
  const expired = await controller72.publish({ entityType: 'thread', payload: { title: 'Old', content: 'Wait' }, isManualRetry: true });
  assert.equal(expired.ok, false);
  assert.equal(expired.errorUi.code, 'idempotency_window_expired');

  controller.destroy();
  controller72.destroy();
});

// 10. server.mjs proxy forwards Origin, If-Match, Idempotency-Key, x-ansible-protocol, ETag, Retry-After, Idempotency-Replayed
//     and forces Cache-Control: private, no-store on /api/v3/drafts*
test('server.mjs proxy forwards draft/idempotency headers and enforces Cache-Control: private, no-store', async () => {
  const seen = [];
  const relay = createHttpServer((req, res) => {
    seen.push({ url: req.url, method: req.method, headers: req.headers });
    res.writeHead(200, {
      'content-type': 'application/json',
      etag: '"4"',
      'retry-after': '2',
      'idempotency-replayed': 'true',
      'cache-control': 'public, max-age=60', // proxy must override for /api/v3/drafts!
    });
    res.end(JSON.stringify({ ok: true }));
  });
  await new Promise((r) => relay.listen(0, '127.0.0.1', r));
  const frontend = createFrontendServer({
    relayBaseUrl: `http://127.0.0.1:${relay.address().port}`,
    logger: null,
  });
  await new Promise((r) => frontend.listen(0, '127.0.0.1', r));

  try {
    const res = await fetch(`http://127.0.0.1:${frontend.address().port}/api/v3/drafts/6f1c2a9e-3b7d-4c55-9a0e-2d8f4b1c7e10`, {
      method: 'PUT',
      headers: {
        'content-type': 'application/json',
        origin: 'https://elix.cool',
        'if-match': '"3"',
        'idempotency-key': '99999999-9999-4999-8999-999999999999',
        'x-ansible-protocol': '3',
      },
      body: JSON.stringify({ expected_author_did: 'did:elix:alice' }),
    });
    assert.equal(res.status, 200);
    assert.equal(res.headers.get('cache-control'), 'private, no-store');
    assert.equal(res.headers.get('etag'), '"4"');
    assert.equal(res.headers.get('retry-after'), '2');
    assert.equal(res.headers.get('idempotency-replayed'), 'true');
    assert.equal(seen[0].headers.origin, 'https://elix.cool');
    assert.equal(seen[0].headers['if-match'], '"3"');
    assert.equal(seen[0].headers['idempotency-key'], '99999999-9999-4999-8999-999999999999');
    assert.equal(seen[0].headers['x-ansible-protocol'], '3');
  } finally {
    await new Promise((r) => frontend.close(r));
    await new Promise((r) => relay.close(r));
  }
});

// 11. web_publication_client.mjs entityId reuse across retries
test('web_publication_client reuses entityId across retry attempts', async () => {
  const identity = createPublicationIdentity({ entityType: 'thread', cryptoImpl: webcrypto });
  const seenEntityIds = [];
  const assertion = {
    id: 'cred-1', rawId: Uint8Array.from([1]).buffer, type: 'public-key',
    response: {
      clientDataJSON: Uint8Array.from([2]).buffer,
      authenticatorData: Uint8Array.from([3]).buffer,
      signature: Uint8Array.from([4]).buffer,
      userHandle: null,
    },
  };
  let failOnce = true;
  const run = () => createPasskeySignedThread({
    relayBaseUrl: 'https://elix.cool',
    cryptoImpl: webcrypto,
    credentials: { async get() { return assertion; } },
    authorDid: 'did:elix:alice',
    targetForumHost: 'https://elix.cool',
    boardId: 'general',
    boardPolicyVersion: 1,
    entityId: identity.entityId,
    title: 'Retryable thread',
    fetchImpl: async (url, init) => {
      const body = init.body ? JSON.parse(init.body) : null;
      if (String(url).endsWith('/challenges')) {
        seenEntityIds.push(body.operation.entity_id);
        return jsonResponse(201, {
          challenge_id: 'c1',
          publicKey: { challenge: 'AQID', rpId: 'elix.cool', allowCredentials: [] },
        });
      }
      if (failOnce) {
        failOnce = false;
        return jsonResponse(503, { error: 'service_unavailable' });
      }
      return jsonResponse(202, { accepted: true, publication: { operation_id: body.operation.operation_id } });
    },
  });

  await assert.rejects(run, (err) => err.publicationIdentity?.entityId === identity.entityId);
  const ok = await run();
  assert.equal(ok.accepted, true);
  assert.deepEqual(seenEntityIds, [identity.entityId, identity.entityId]);
});

for (const { name, fn } of tests) {
  await fn();
  console.log(`ok - ${name}`);
}
