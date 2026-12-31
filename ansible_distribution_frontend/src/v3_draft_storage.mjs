// V3 Draft Local Encrypted Storage — IndexedDB `elix-drafts` + In-Memory Adapter.
// Zero runtime dependencies. Never falls back to plaintext localStorage.
//
// Schema (IndexedDB `elix-drafts`, version 1):
// - `drafts`: keyPath ['owner_did', 'id'] — metadata + AES-GCM ciphertext/nonce
// - `keys`: keyPath 'owner_did' — non-extractable AES-256-GCM CryptoKey + keyId + generation
// - `pending_operations`: keyPath ['owner_did', 'op_id'] — encrypted pending deletes & publish keys

import {
  LOCAL_DRAFT_AAD_PREFIX,
  LOCAL_PENDING_AAD_PREFIX,
  buildDraftAad,
  decryptAesGcmJson,
  encryptAesGcmJson,
  generateAccountAesKey,
  toBase64Url,
} from './v3_draft_crypto.mjs';

export const DRAFT_DB_NAME = 'elix-drafts';
export const DRAFT_DB_VERSION = 1;
export const GUEST_NAMESPACE_PREFIX = 'guest:';

export function buildGuestOwnerId(cryptoImpl = globalThis.crypto) {
  const id = typeof cryptoImpl?.randomUUID === 'function'
    ? cryptoImpl.randomUUID()
    : fallbackUuid(cryptoImpl);
  return `${GUEST_NAMESPACE_PREFIX}${id}`;
}

export function isGuestOwnerId(ownerDid) {
  return typeof ownerDid === 'string' && ownerDid.startsWith(GUEST_NAMESPACE_PREFIX);
}

/**
 * In-memory encrypted DraftStorageAdapter (same encryption & key isolation as
 * IndexedDB, used for unit tests and environments without IndexedDB).
 */
export function createMemoryDraftStorage({ cryptoImpl = globalThis.crypto } = {}) {
  const drafts = new Map(); // `${ownerDid}\0${id}` -> encrypted row
  const keys = new Map(); // ownerDid -> { owner_did, keyId, generation, key, saved_at }
  const pending = new Map(); // `${ownerDid}\0${opId}` -> encrypted row
  let failWrites = false;

  async function getOrCreateKeyRecord(ownerDid) {
    assertOwner(ownerDid);
    let record = keys.get(ownerDid);
    if (!record) {
      const key = await generateAccountAesKey({ cryptoImpl, extractable: false });
      const keyId = `dk_local_${randomSuffix(cryptoImpl)}`;
      record = {
        owner_did: ownerDid,
        keyId,
        generation: 1,
        key,
        saved_at: new Date().toISOString(),
      };
      keys.set(ownerDid, record);
    }
    return record;
  }

  async function rotateKeyRecord(ownerDid) {
    assertOwner(ownerDid);
    const prev = keys.get(ownerDid);
    const generation = (prev?.generation ?? 0) + 1;
    const key = await generateAccountAesKey({ cryptoImpl, extractable: false });
    const keyId = `dk_local_g${generation}_${randomSuffix(cryptoImpl)}`;
    const record = {
      owner_did: ownerDid,
      keyId,
      generation,
      key,
      saved_at: new Date().toISOString(),
    };
    keys.set(ownerDid, record);
    return record;
  }

  async function deleteKeyRecord(ownerDid) {
    keys.delete(ownerDid);
  }

  async function putDraft(ownerDid, draftRecord) {
    assertOwner(ownerDid);
    if (failWrites) throw new Error('local_storage_write_failed');
    const keyRecord = await getOrCreateKeyRecord(ownerDid);
    const id = normalizeDraftId(draftRecord.id);
    const aad = buildDraftAad({
      prefix: LOCAL_DRAFT_AAD_PREFIX,
      ownerDid,
      draftId: id,
    });
    const encrypted = await encryptAesGcmJson({
      key: keyRecord.key,
      value: {
        title: String(draftRecord.title ?? ''),
        body: String(draftRecord.body ?? ''),
        metadata: isPlainObject(draftRecord.metadata) ? structuredClone(draftRecord.metadata) : {},
      },
      aad,
      cryptoImpl,
    });
    const row = buildStoredDraftRow(ownerDid, id, draftRecord, encrypted);
    drafts.set(compositeKey(ownerDid, id), row);
    return row;
  }

  async function getDraft(ownerDid, id) {
    assertOwner(ownerDid);
    const normalizedId = normalizeDraftId(id);
    const row = drafts.get(compositeKey(ownerDid, normalizedId));
    if (!row) return null;
    const keyRecord = keys.get(ownerDid);
    if (!keyRecord?.key) return null;
    return decryptDraftRow(row, keyRecord.key, cryptoImpl);
  }

  async function listDrafts(ownerDid) {
    assertOwner(ownerDid);
    const keyRecord = keys.get(ownerDid);
    if (!keyRecord?.key) return [];
    const results = [];
    for (const row of drafts.values()) {
      if (row.owner_did !== ownerDid) continue;
      results.push(await decryptDraftRow(row, keyRecord.key, cryptoImpl));
    }
    return results.sort(compareDraftUpdatedDesc);
  }

  async function deleteDraft(ownerDid, id) {
    assertOwner(ownerDid);
    drafts.delete(compositeKey(ownerDid, normalizeDraftId(id)));
  }

  async function putPendingOperation(ownerDid, op) {
    assertOwner(ownerDid);
    if (failWrites) throw new Error('local_storage_write_failed');
    const keyRecord = await getOrCreateKeyRecord(ownerDid);
    const opId = String(op.op_id ?? op.id ?? '').trim();
    if (!opId) throw new TypeError('pending operation op_id is required');
    const aad = buildDraftAad({
      prefix: LOCAL_PENDING_AAD_PREFIX,
      ownerDid,
      draftId: opId,
    });
    const encrypted = await encryptAesGcmJson({
      key: keyRecord.key,
      value: op.payload ?? {},
      aad,
      cryptoImpl,
    });
    const row = {
      owner_did: ownerDid,
      op_id: opId,
      type: String(op.type),
      draft_id: op.draft_id ? normalizeDraftId(op.draft_id) : null,
      created_at: op.created_at ?? new Date().toISOString(),
      ciphertext: encrypted.ciphertext,
      nonce: encrypted.nonce,
    };
    pending.set(compositeKey(ownerDid, opId), row);
    return row;
  }

  async function listPendingOperations(ownerDid) {
    assertOwner(ownerDid);
    const keyRecord = keys.get(ownerDid);
    if (!keyRecord?.key) return [];
    const out = [];
    for (const row of pending.values()) {
      if (row.owner_did !== ownerDid) continue;
      const aad = buildDraftAad({
        prefix: LOCAL_PENDING_AAD_PREFIX,
        ownerDid,
        draftId: row.op_id,
      });
      const payload = await decryptAesGcmJson({
        key: keyRecord.key,
        ciphertext: row.ciphertext,
        nonce: row.nonce,
        aad,
        cryptoImpl,
      });
      out.push({
        owner_did: row.owner_did,
        op_id: row.op_id,
        type: row.type,
        draft_id: row.draft_id,
        created_at: row.created_at,
        payload,
      });
    }
    return out;
  }

  async function deletePendingOperation(ownerDid, opId) {
    assertOwner(ownerDid);
    pending.delete(compositeKey(ownerDid, String(opId)));
  }

  async function clearAccountData(ownerDid, { deleteKey = false } = {}) {
    assertOwner(ownerDid);
    for (const [k, row] of drafts.entries()) {
      if (row.owner_did === ownerDid) drafts.delete(k);
    }
    for (const [k, row] of pending.entries()) {
      if (row.owner_did === ownerDid) pending.delete(k);
    }
    if (deleteKey) keys.delete(ownerDid);
  }

  async function clearSyncedDrafts(ownerDid) {
    assertOwner(ownerDid);
    for (const [k, row] of drafts.entries()) {
      if (row.owner_did === ownerDid && row.dirty === false && row.state === 'saved') {
        drafts.delete(k);
      }
    }
  }

  async function migrateGuestDrafts(guestDid, accountDid) {
    if (!isGuestOwnerId(guestDid)) {
      throw new Error('migrate_requires_guest_owner');
    }
    assertOwner(accountDid);
    const guestDrafts = await listDrafts(guestDid);
    const migrated = [];
    for (const draft of guestDrafts) {
      await putDraft(accountDid, {
        ...draft,
        owner_did: accountDid,
        base_revision: 0,
        etag: null,
        dirty: true,
        state: 'editing',
      });
      migrated.push(draft.id);
    }
    await clearAccountData(guestDid, { deleteKey: true });
    return migrated;
  }

  return {
    getOrCreateKeyRecord,
    rotateKeyRecord,
    deleteKeyRecord,
    putDraft,
    getDraft,
    listDrafts,
    deleteDraft,
    putPendingOperation,
    listPendingOperations,
    deletePendingOperation,
    clearAccountData,
    clearSyncedDrafts,
    migrateGuestDrafts,
    // Test helpers (no plaintext exposed)
    _setFailWrites(value) { failWrites = Boolean(value); },
    _inspectRawDraft(ownerDid, id) { return drafts.get(compositeKey(ownerDid, normalizeDraftId(id))) ?? null; },
    _hasKey(ownerDid) { return keys.has(ownerDid); },
  };
}

/**
 * Browser IndexedDB `elix-drafts` storage adapter.
 * Never falls back to plaintext localStorage; if IndexedDB is unavailable or
 * throws, callers retain in-memory state and set `localPersisted = false`.
 */
export function createIndexedDbDraftStorage({
  indexedDBImpl = globalThis.indexedDB,
  cryptoImpl = globalThis.crypto,
} = {}) {
  let dbPromise = null;

  function openDb() {
    if (!indexedDBImpl || typeof indexedDBImpl.open !== 'function') {
      return Promise.reject(new Error('indexeddb_unavailable'));
    }
    if (!dbPromise) {
      dbPromise = new Promise((resolve, reject) => {
        const req = indexedDBImpl.open(DRAFT_DB_NAME, DRAFT_DB_VERSION);
        req.onupgradeneeded = () => {
          const db = req.result;
          if (!db.objectStoreNames.contains('drafts')) {
            const store = db.createObjectStore('drafts', { keyPath: ['owner_did', 'id'] });
            store.createIndex('by_owner', 'owner_did', { unique: false });
          }
          if (!db.objectStoreNames.contains('keys')) {
            db.createObjectStore('keys', { keyPath: 'owner_did' });
          }
          if (!db.objectStoreNames.contains('pending_operations')) {
            const store = db.createObjectStore('pending_operations', { keyPath: ['owner_did', 'op_id'] });
            store.createIndex('by_owner', 'owner_did', { unique: false });
          }
        };
        req.onsuccess = () => resolve(req.result);
        req.onerror = () => {
          dbPromise = null;
          reject(req.error ?? new Error('indexeddb_open_failed'));
        };
      });
    }
    return dbPromise;
  }

  async function withStore(storeName, mode, fn) {
    const db = await openDb();
    return new Promise((resolve, reject) => {
      const tx = db.transaction(storeName, mode);
      const store = tx.objectStore(storeName);
      let result;
      try {
        result = fn(store);
      } catch (error) {
        reject(error);
        return;
      }
      // A successful request can still be rolled back at commit (e.g. quota).
      tx.oncomplete = () => resolve(result?.result);
      tx.onabort = () => reject(tx.error ?? new Error('indexeddb_tx_aborted'));
    });
  }

  async function getKeyRecord(ownerDid) {
    return withStore('keys', 'readonly', (store) => store.get(ownerDid));
  }

  async function getOrCreateKeyRecord(ownerDid) {
    assertOwner(ownerDid);
    const existing = await getKeyRecord(ownerDid);
    if (existing?.key) return existing;
    const key = await generateAccountAesKey({ cryptoImpl, extractable: false });
    const record = {
      owner_did: ownerDid,
      keyId: `dk_local_${randomSuffix(cryptoImpl)}`,
      generation: 1,
      key,
      saved_at: new Date().toISOString(),
    };
    // Concurrent first edits in two tabs must never overwrite the winning key.
    try {
      await withStore('keys', 'readwrite', store => store.add(record));
    } catch (error) {
      if (error?.name !== 'ConstraintError') throw error;
      const winner = await getKeyRecord(ownerDid);
      if (!winner?.key) throw error;
      return winner;
    }
    return record;
  }

  async function rotateKeyRecord(ownerDid) {
    assertOwner(ownerDid);
    const prev = await getKeyRecord(ownerDid).catch(() => null);
    const generation = (prev?.generation ?? 0) + 1;
    const key = await generateAccountAesKey({ cryptoImpl, extractable: false });
    const record = {
      owner_did: ownerDid,
      keyId: `dk_local_g${generation}_${randomSuffix(cryptoImpl)}`,
      generation,
      key,
      saved_at: new Date().toISOString(),
    };
    await withStore('keys', 'readwrite', (store) => store.put(record));
    return record;
  }

  async function deleteKeyRecord(ownerDid) {
    assertOwner(ownerDid);
    await withStore('keys', 'readwrite', (store) => store.delete(ownerDid));
  }

  async function putDraft(ownerDid, draftRecord) {
    assertOwner(ownerDid);
    const keyRecord = await getOrCreateKeyRecord(ownerDid);
    const id = normalizeDraftId(draftRecord.id);
    const aad = buildDraftAad({
      prefix: LOCAL_DRAFT_AAD_PREFIX,
      ownerDid,
      draftId: id,
    });
    const encrypted = await encryptAesGcmJson({
      key: keyRecord.key,
      value: {
        title: String(draftRecord.title ?? ''),
        body: String(draftRecord.body ?? ''),
        metadata: isPlainObject(draftRecord.metadata) ? structuredClone(draftRecord.metadata) : {},
      },
      aad,
      cryptoImpl,
    });
    const row = buildStoredDraftRow(ownerDid, id, draftRecord, encrypted);
    await withStore('drafts', 'readwrite', (store) => store.put(row));
    return row;
  }

  async function getDraft(ownerDid, id) {
    assertOwner(ownerDid);
    const normalizedId = normalizeDraftId(id);
    const row = await withStore('drafts', 'readonly', (store) => store.get([ownerDid, normalizedId]));
    if (!row) return null;
    const keyRecord = await getKeyRecord(ownerDid);
    if (!keyRecord?.key) return null;
    return decryptDraftRow(row, keyRecord.key, cryptoImpl);
  }

  async function listDrafts(ownerDid) {
    assertOwner(ownerDid);
    const keyRecord = await getKeyRecord(ownerDid);
    if (!keyRecord?.key) return [];
    const rows = await withStore('drafts', 'readonly', (store) => store.index('by_owner').getAll(ownerDid));
    const decrypted = [];
    for (const row of rows ?? []) {
      decrypted.push(await decryptDraftRow(row, keyRecord.key, cryptoImpl));
    }
    return decrypted.sort(compareDraftUpdatedDesc);
  }

  async function deleteDraft(ownerDid, id) {
    assertOwner(ownerDid);
    await withStore('drafts', 'readwrite', (store) => store.delete([ownerDid, normalizeDraftId(id)]));
  }

  async function putPendingOperation(ownerDid, op) {
    assertOwner(ownerDid);
    const keyRecord = await getOrCreateKeyRecord(ownerDid);
    const opId = String(op.op_id ?? op.id ?? '').trim();
    if (!opId) throw new TypeError('pending operation op_id is required');
    const aad = buildDraftAad({
      prefix: LOCAL_PENDING_AAD_PREFIX,
      ownerDid,
      draftId: opId,
    });
    const encrypted = await encryptAesGcmJson({
      key: keyRecord.key,
      value: op.payload ?? {},
      aad,
      cryptoImpl,
    });
    const row = {
      owner_did: ownerDid,
      op_id: opId,
      type: String(op.type),
      draft_id: op.draft_id ? normalizeDraftId(op.draft_id) : null,
      created_at: op.created_at ?? new Date().toISOString(),
      ciphertext: encrypted.ciphertext,
      nonce: encrypted.nonce,
    };
    await withStore('pending_operations', 'readwrite', (store) => store.put(row));
    return row;
  }

  async function listPendingOperations(ownerDid) {
    assertOwner(ownerDid);
    const keyRecord = await getKeyRecord(ownerDid);
    if (!keyRecord?.key) return [];
    const rows = await withStore('pending_operations', 'readonly', (store) =>
      store.index('by_owner').getAll(ownerDid),
    );
    const out = [];
    for (const row of rows ?? []) {
      const aad = buildDraftAad({
        prefix: LOCAL_PENDING_AAD_PREFIX,
        ownerDid,
        draftId: row.op_id,
      });
      const payload = await decryptAesGcmJson({
        key: keyRecord.key,
        ciphertext: row.ciphertext,
        nonce: row.nonce,
        aad,
        cryptoImpl,
      });
      out.push({
        owner_did: row.owner_did,
        op_id: row.op_id,
        type: row.type,
        draft_id: row.draft_id,
        created_at: row.created_at,
        payload,
      });
    }
    return out;
  }

  async function deletePendingOperation(ownerDid, opId) {
    assertOwner(ownerDid);
    await withStore('pending_operations', 'readwrite', (store) => store.delete([ownerDid, String(opId)]));
  }

  async function clearAccountData(ownerDid, { deleteKey = false } = {}) {
    assertOwner(ownerDid);
    const draftRows = await withStore('drafts', 'readonly', (store) => store.index('by_owner').getAll(ownerDid));
    for (const row of draftRows ?? []) {
      await deleteDraft(ownerDid, row.id);
    }
    const opRows = await withStore('pending_operations', 'readonly', (store) =>
      store.index('by_owner').getAll(ownerDid),
    );
    for (const row of opRows ?? []) {
      await deletePendingOperation(ownerDid, row.op_id);
    }
    if (deleteKey) {
      await deleteKeyRecord(ownerDid);
    }
  }

  async function clearSyncedDrafts(ownerDid) {
    assertOwner(ownerDid);
    const draftRows = await withStore('drafts', 'readonly', (store) => store.index('by_owner').getAll(ownerDid));
    for (const row of draftRows ?? []) {
      if (row.dirty === false && row.state === 'saved') {
        await deleteDraft(ownerDid, row.id);
      }
    }
  }

  async function migrateGuestDrafts(guestDid, accountDid) {
    if (!isGuestOwnerId(guestDid)) {
      throw new Error('migrate_requires_guest_owner');
    }
    assertOwner(accountDid);
    const guestDrafts = await listDrafts(guestDid);
    const migrated = [];
    for (const draft of guestDrafts) {
      await putDraft(accountDid, {
        ...draft,
        owner_did: accountDid,
        base_revision: 0,
        etag: null,
        dirty: true,
        state: 'editing',
      });
      migrated.push(draft.id);
    }
    await clearAccountData(guestDid, { deleteKey: true });
    return migrated;
  }

  return {
    getOrCreateKeyRecord,
    rotateKeyRecord,
    deleteKeyRecord,
    putDraft,
    getDraft,
    listDrafts,
    deleteDraft,
    putPendingOperation,
    listPendingOperations,
    deletePendingOperation,
    clearAccountData,
    clearSyncedDrafts,
    migrateGuestDrafts,
  };
}

function buildStoredDraftRow(ownerDid, id, draftRecord, encrypted) {
  return {
    owner_did: ownerDid,
    id,
    kind: draftRecord.kind ?? 'post',
    post_type: draftRecord.post_type ?? null,
    board_id: draftRecord.board_id ?? null,
    thread_id: draftRecord.thread_id ?? null,
    parent_post_id: draftRecord.parent_post_id ?? null,
    base_revision: Number.isInteger(draftRecord.base_revision) ? draftRecord.base_revision : 0,
    etag: draftRecord.etag ?? null,
    local_version: Number.isInteger(draftRecord.local_version) ? draftRecord.local_version : 1,
    state: draftRecord.state ?? 'editing',
    dirty: draftRecord.dirty !== false,
    expires_at: draftRecord.expires_at ?? null,
    updated_at: draftRecord.updated_at ?? null,
    local_updated_at: draftRecord.local_updated_at ?? new Date().toISOString(),
    ciphertext: encrypted.ciphertext,
    nonce: encrypted.nonce,
  };
}

async function decryptDraftRow(row, key, cryptoImpl) {
  const aad = buildDraftAad({
    prefix: LOCAL_DRAFT_AAD_PREFIX,
    ownerDid: row.owner_did,
    draftId: row.id,
  });
  const decrypted = await decryptAesGcmJson({
    key,
    ciphertext: row.ciphertext,
    nonce: row.nonce,
    aad,
    cryptoImpl,
  });
  return {
    owner_did: row.owner_did,
    id: row.id,
    kind: row.kind,
    post_type: row.post_type,
    board_id: row.board_id,
    thread_id: row.thread_id,
    parent_post_id: row.parent_post_id,
    title: String(decrypted?.title ?? ''),
    body: String(decrypted?.body ?? ''),
    metadata: isPlainObject(decrypted?.metadata) ? decrypted.metadata : {},
    base_revision: row.base_revision,
    etag: row.etag,
    local_version: row.local_version,
    state: row.state,
    dirty: row.dirty,
    expires_at: row.expires_at,
    updated_at: row.updated_at,
    local_updated_at: row.local_updated_at,
  };
}

function compareDraftUpdatedDesc(a, b) {
  const ta = a.local_updated_at || a.updated_at || '';
  const tb = b.local_updated_at || b.updated_at || '';
  return tb.localeCompare(ta) || b.id.localeCompare(a.id);
}

function compositeKey(ownerDid, id) {
  return `${ownerDid}\0${id}`;
}

function normalizeDraftId(id) {
  const value = String(id ?? '').trim().toLowerCase();
  if (!value) throw new TypeError('draft id is required');
  return value;
}

function assertOwner(ownerDid) {
  if (!ownerDid || typeof ownerDid !== 'string') {
    throw new TypeError('ownerDid is required');
  }
}

function isPlainObject(value) {
  return Boolean(value && typeof value === 'object' && !Array.isArray(value));
}

function randomSuffix(cryptoImpl) {
  const bytes = new Uint8Array(8);
  cryptoImpl.getRandomValues(bytes);
  return toBase64Url(bytes);
}

function fallbackUuid(cryptoImpl) {
  const bytes = new Uint8Array(16);
  cryptoImpl.getRandomValues(bytes);
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const hex = [...bytes].map((b) => b.toString(16).padStart(2, '0')).join('');
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}
