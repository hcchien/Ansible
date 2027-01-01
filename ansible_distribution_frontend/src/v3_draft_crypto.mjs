// V3 End-to-End Encrypted Drafts — DraftCipher & DraftKeyProvider.
// Uses WebCrypto AES-256-GCM with random 12-byte nonces and AAD binding
// purpose prefix + ownerDid + draftId + keyId (never server revision).
// Cross-device DK management (Passkey PRF / Recovery Code Argon2id via
// /api/v3/draft-keys) is stubbed behind DraftKeyProvider pending v0.3 sign-off.

const textEncoder = new TextEncoder();
const textDecoder = new TextDecoder('utf-8', { fatal: true });

export const DRAFT_CIPHER_ALG = 'A256GCM';
// Legacy Web server-draft AAD prefix (phase 1, before v0.3 alignment).
export const DRAFT_AAD_PREFIX = 'elix-draft-v1';
// v0.3 §2.2 AAD: UTF-8(prefix) || 0x00 || did || 0x00 || draft_id || 0x00 || key_id || 0x00 || kind
export const DRAFT_AAD_PREFIX_V03 = 'elix:composer-draft:v1';
export const DRAFT_PADDING_BUCKETS = Object.freeze([1024, 4096, 16384, 65536, 188416]);
export const LOCAL_DRAFT_AAD_PREFIX = 'elix-local-draft-v1';
export const LOCAL_PENDING_AAD_PREFIX = 'elix-local-pending-v1';

export class DraftCryptoError extends Error {
  constructor(code, message, options = {}) {
    super(message ?? code);
    this.name = 'DraftCryptoError';
    this.code = code;
    if (options.cause) this.cause = options.cause;
    if (options.keyId) this.keyId = options.keyId;
  }
}

/** v0.3 §2.2 AAD, byte-identical to Flutter E2eDraftPayloadCodec.buildAad. */
export function buildDraftAadV03({ ownerDid, draftId, keyId, kind }) {
  const did = String(ownerDid ?? '').trim();
  const id = String(draftId ?? '').trim().toLowerCase();
  const kid = String(keyId ?? '').trim();
  const k = kind === 'reply' ? 'reply' : 'post';
  if (!did || !id) {
    throw new DraftCryptoError('invalid_aad_inputs', 'ownerDid and draftId are required');
  }
  const parts = [DRAFT_AAD_PREFIX_V03, did, id, kid, k].map((part) => textEncoder.encode(part));
  const total = parts.reduce((n, part) => n + part.byteLength, 0) + parts.length - 1;
  const out = new Uint8Array(total);
  let offset = 0;
  parts.forEach((part, i) => {
    out.set(part, offset);
    offset += part.byteLength;
    if (i < parts.length - 1) out[offset++] = 0x00;
  });
  return out;
}

export function padDraftPlaintext(bytes) {
  const needed = bytes.byteLength + 4;
  const bucket = DRAFT_PADDING_BUCKETS.find((b) => b >= needed);
  if (!bucket) throw new DraftCryptoError('draft_too_large', 'Draft plaintext exceeds the largest padding bucket');
  const out = new Uint8Array(bucket);
  new DataView(out.buffer).setUint32(0, bytes.byteLength, false);
  out.set(bytes, 4);
  return out;
}

export function unpadDraftPlaintext(padded) {
  if (padded.byteLength < 4) throw new DraftCryptoError('decryption_failed', 'truncated_padding_header');
  const length = new DataView(padded.buffer, padded.byteOffset, padded.byteLength).getUint32(0, false);
  if (length > padded.byteLength - 4) throw new DraftCryptoError('decryption_failed', 'invalid_padding_length');
  return padded.subarray(4, 4 + length);
}

/** Legacy phase-1 Web AAD (pipe-separated). Kept for local IndexedDB rows and decrypt fallback. */
export function buildDraftAad({ prefix = DRAFT_AAD_PREFIX, ownerDid, draftId, keyId }) {
  const normalizedOwner = String(ownerDid ?? '').trim();
  const normalizedDraftId = String(draftId ?? '').trim().toLowerCase();
  const normalizedKeyId = String(keyId ?? '').trim();
  if (!normalizedOwner || !normalizedDraftId) {
    throw new DraftCryptoError('invalid_aad_inputs', 'ownerDid and draftId are required');
  }
  const parts = [prefix, normalizedOwner, normalizedDraftId];
  if (normalizedKeyId) parts.push(normalizedKeyId);
  return textEncoder.encode(parts.join('|'));
}

export function toBase64Url(bytes) {
  const view = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
  if (typeof Buffer === 'function') {
    return Buffer.from(view).toString('base64url');
  }
  let binary = '';
  for (let i = 0; i < view.length; i += 1) {
    binary += String.fromCharCode(view[i]);
  }
  return globalThis.btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

export function fromBase64Url(value) {
  const normalized = String(value ?? '').replace(/-/g, '+').replace(/_/g, '/');
  const padded = normalized.padEnd(normalized.length + ((4 - (normalized.length % 4)) % 4), '=');
  if (typeof Buffer === 'function') {
    return new Uint8Array(Buffer.from(padded, 'base64'));
  }
  const binary = globalThis.atob(padded);
  const out = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i += 1) {
    out[i] = binary.charCodeAt(i);
  }
  return out;
}

export async function generateAccountAesKey({ cryptoImpl = globalThis.crypto, extractable = false } = {}) {
  assertWebCrypto(cryptoImpl);
  return cryptoImpl.subtle.generateKey(
    { name: 'AES-GCM', length: 256 },
    Boolean(extractable),
    ['encrypt', 'decrypt'],
  );
}

export async function encryptAesGcmJson({
  key,
  value,
  aad,
  cryptoImpl = globalThis.crypto,
}) {
  assertWebCrypto(cryptoImpl);
  const nonce = new Uint8Array(12);
  cryptoImpl.getRandomValues(nonce);
  const plaintext = textEncoder.encode(JSON.stringify(value));
  const encrypted = await cryptoImpl.subtle.encrypt(
    { name: 'AES-GCM', iv: nonce, additionalData: aad },
    key,
    plaintext,
  );
  return {
    ciphertext: toBase64Url(new Uint8Array(encrypted)),
    nonce: toBase64Url(nonce),
  };
}

export async function decryptAesGcmJson({
  key,
  ciphertext,
  nonce,
  aad,
  cryptoImpl = globalThis.crypto,
}) {
  assertWebCrypto(cryptoImpl);
  const iv = fromBase64Url(nonce);
  if (iv.byteLength !== 12) {
    throw new DraftCryptoError('invalid_nonce', 'AES-GCM nonce must be 12 bytes');
  }
  const ct = fromBase64Url(ciphertext);
  let plaintext;
  try {
    plaintext = await cryptoImpl.subtle.decrypt(
      { name: 'AES-GCM', iv, additionalData: aad },
      key,
      ct,
    );
  } catch (cause) {
    throw new DraftCryptoError('decryption_failed', 'AES-GCM authentication failed', { cause });
  }
  try {
    return JSON.parse(textDecoder.decode(new Uint8Array(plaintext)));
  } catch (cause) {
    throw new DraftCryptoError('invalid_plaintext_json', 'Decrypted draft is not valid JSON', { cause });
  }
}

/**
 * DraftCipher implementation using WebCrypto AES-256-GCM.
 *
 * Interface:
 * - encrypt(plaintextDraft, { ownerDid, draftId }) -> { ciphertext, nonce, keyId, alg }
 * - decrypt(encryptedPayload, { ownerDid, draftId }) -> plaintextDraft
 */
export const DRAFT_ROUTING_FIELDS = Object.freeze([
  'post_type', 'board_id', 'thread_id', 'parent_post_id',
]);

// Same field order and null-omission as Flutter V3DraftPlaintext.toJson().
export function buildDraftPlaintextV03(d) {
  const out = {};
  for (const f of DRAFT_ROUTING_FIELDS) {
    if (d?.[f] != null) out[f] = d[f];
  }
  out.title = String(d?.title ?? '');
  out.body = String(d?.body ?? '');
  out.metadata = clonePlainMetadata(d?.metadata);
  if (d?.client_updated_at != null && d.client_updated_at !== '') {
    const date = new Date(d.client_updated_at);
    if (Number.isNaN(date.getTime())) {
      throw new DraftCryptoError('invalid_plaintext_json', 'Invalid client_updated_at');
    }
    let timestamp = date.toISOString();
    // Dart writes microseconds when a timestamp is more precise than milliseconds.
    const fraction = typeof d.client_updated_at === 'string'
      ? d.client_updated_at.match(/[T ]\d{2}:\d{2}:\d{2}[.,](\d+)/i)?.[1] : null;
    if (fraction && fraction.length > 3) {
      const micro = fraction.slice(0, 6).padEnd(6, '0');
      if (!micro.endsWith('000')) timestamp = timestamp.slice(0, -5) + '.' + micro + 'Z';
    }
    out.client_updated_at = timestamp;
  }
  if (d?.device_id != null) out.device_id = d.device_id;
  return out;
}

export function createAesGcmDraftCipher({
  keyProvider,
  cryptoImpl = globalThis.crypto,
  aadPrefix = DRAFT_AAD_PREFIX,
} = {}) {
  if (!keyProvider || typeof keyProvider.getKey !== 'function') {
    throw new TypeError('keyProvider with getKey(ownerDid, keyId?) is required');
  }
  assertWebCrypto(cryptoImpl);

  async function encrypt(plaintextDraft, { ownerDid, draftId, kind = 'post' } = {}) {
    const keyRecord = await keyProvider.getKey(ownerDid);
    if (!keyRecord?.key || !keyRecord?.keyId) {
      throw new DraftCryptoError('draft_key_locked', 'Draft key is not unlocked on this device');
    }
    const aad = buildDraftAadV03({ ownerDid, draftId, keyId: keyRecord.keyId, kind });
    const payload = buildDraftPlaintextV03(plaintextDraft);
    const nonceBytes = new Uint8Array(12);
    cryptoImpl.getRandomValues(nonceBytes);
    const padded = padDraftPlaintext(textEncoder.encode(JSON.stringify(payload)));
    const encrypted = await cryptoImpl.subtle.encrypt(
      { name: 'AES-GCM', iv: nonceBytes, additionalData: aad },
      keyRecord.key,
      padded,
    );
    const ciphertext = toBase64Url(new Uint8Array(encrypted));
    const nonce = toBase64Url(nonceBytes);
    return {
      ciphertext,
      nonce,
      keyId: keyRecord.keyId,
      alg: DRAFT_CIPHER_ALG,
    };
  }

  async function decrypt(encryptedPayload, { ownerDid, draftId, kind = 'post' } = {}) {
    if (!encryptedPayload?.ciphertext || !encryptedPayload?.nonce) {
      throw new DraftCryptoError('invalid_encrypted_payload', 'Missing ciphertext or nonce');
    }
    const alg = encryptedPayload.alg ?? DRAFT_CIPHER_ALG;
    if (alg !== DRAFT_CIPHER_ALG && alg !== 'AES-256-GCM') {
      throw new DraftCryptoError('unsupported_cipher_alg', `Unsupported draft cipher alg: ${alg}`);
    }
    const requestedKeyId = encryptedPayload.keyId ?? encryptedPayload.key_id;
    const keyRecord = await keyProvider.getKey(ownerDid, requestedKeyId);
    if (!keyRecord?.key) {
      if (keyRecord?.reason === 'key_generation_mismatch') {
        throw new DraftCryptoError('undecryptable_key_mismatch', 'Draft encrypted with a reset/older key', {
          keyId: requestedKeyId,
        });
      }
      throw new DraftCryptoError('draft_key_locked', 'Draft key is locked on this device', {
        keyId: requestedKeyId,
      });
    }
    const keyId = requestedKeyId ?? keyRecord.keyId;
    const iv = fromBase64Url(encryptedPayload.nonce);
    if (iv.byteLength !== 12) {
      throw new DraftCryptoError('invalid_nonce', 'AES-GCM nonce must be 12 bytes');
    }
    const ct = fromBase64Url(encryptedPayload.ciphertext);
    async function open(aad) {
      try {
        return new Uint8Array(await cryptoImpl.subtle.decrypt(
          { name: 'AES-GCM', iv, additionalData: aad }, keyRecord.key, ct));
      } catch {
        return null;
      }
    }
    let legacy = false;
    let plainBytes = await open(buildDraftAadV03({ ownerDid, draftId, keyId, kind }));
    let decrypted;
    if (plainBytes) {
      try {
        decrypted = JSON.parse(textDecoder.decode(unpadDraftPlaintext(plainBytes)));
      } catch (cause) {
        throw new DraftCryptoError('invalid_plaintext_json', 'Decrypted draft is not valid JSON', { cause });
      }
    } else {
      // Fallback: phase-1 Web ciphertext (pipe AAD, unpadded JSON).
      plainBytes = await open(buildDraftAad({ prefix: aadPrefix, ownerDid, draftId, keyId }));
      if (!plainBytes) throw new DraftCryptoError('decryption_failed', 'AES-GCM authentication failed');
      legacy = true;
      try {
        decrypted = JSON.parse(textDecoder.decode(plainBytes));
      } catch (cause) {
        throw new DraftCryptoError('invalid_plaintext_json', 'Decrypted draft is not valid JSON', { cause });
      }
    }
    const routing = {};
    for (const f of [...DRAFT_ROUTING_FIELDS, 'client_updated_at', 'device_id']) {
      if (decrypted && Object.prototype.hasOwnProperty.call(decrypted, f)) routing[f] = decrypted[f];
    }
    return {
      ...routing,
      title: String(decrypted?.title ?? ''),
      body: String(decrypted?.body ?? ''),
      metadata: clonePlainMetadata(decrypted?.metadata),
      ...(legacy ? { legacyCiphertext: true } : {}),
    };
  }

  return { encrypt, decrypt };
}

/**
 * In-memory DraftKeyProvider for unit tests and local harnesses.
 * Supports locking/unlocking and key rotation/reset simulation.
 */
export function createInMemoryDraftKeyProvider({ cryptoImpl = globalThis.crypto } = {}) {
  assertWebCrypto(cryptoImpl);
  // ownerDid -> { activeKeyId, generation, locked, keys: Map<keyId, CryptoKey> }
  const accounts = new Map();

  async function ensureAccount(ownerDid) {
    let entry = accounts.get(ownerDid);
    if (!entry) {
      const key = await generateAccountAesKey({ cryptoImpl, extractable: false });
      const keyId = `dk_mem_${randomToken(cryptoImpl)}`;
      entry = {
        activeKeyId: keyId,
        generation: 1,
        locked: false,
        keys: new Map([[keyId, key]]),
      };
      accounts.set(ownerDid, entry);
    }
    return entry;
  }

  async function getKey(ownerDid, requestedKeyId = null) {
    const entry = await ensureAccount(ownerDid);
    if (entry.locked) return null;
    if (requestedKeyId) {
      const found = entry.keys.get(requestedKeyId);
      if (!found) {
        return { key: null, keyId: requestedKeyId, reason: 'key_generation_mismatch' };
      }
      return { keyId: requestedKeyId, key: found, generation: entry.generation };
    }
    return {
      keyId: entry.activeKeyId,
      key: entry.keys.get(entry.activeKeyId),
      generation: entry.generation,
    };
  }

  function setLocked(ownerDid, locked) {
    const entry = accounts.get(ownerDid);
    if (entry) entry.locked = Boolean(locked);
  }

  async function resetDraftKey(ownerDid) {
    const prev = accounts.get(ownerDid);
    const generation = (prev?.generation ?? 0) + 1;
    const key = await generateAccountAesKey({ cryptoImpl, extractable: false });
    const keyId = `dk_mem_g${generation}_${randomToken(cryptoImpl)}`;
    accounts.set(ownerDid, {
      activeKeyId: keyId,
      generation,
      locked: false,
      keys: new Map([[keyId, key]]),
    });
    return { keyId, generation };
  }

  async function deleteLocalKey(ownerDid) {
    accounts.delete(ownerDid);
  }

  return {
    getKey,
    setLocked,
    resetDraftKey,
    deleteLocalKey,
    isStub: false,
  };
}

/**
 * Stub DraftKeyProvider for production wiring until v0.3 cross-device key
 * envelopes (/api/v3/draft-keys, Passkey PRF separate get(), and Recovery Code
 * Argon2id via lazy hash-wasm) are finalized by HC & Backend.
 *
 * Uses per-account non-extractable CryptoKey persisted in DraftStorageAdapter's
 * `keys` store so local encryption and single-browser E2EE work immediately.
 */
export function createStubDraftKeyProvider({
  storage,
  cryptoImpl = globalThis.crypto,
} = {}) {
  assertWebCrypto(cryptoImpl);

  async function getKey(ownerDid, requestedKeyId = null) {
    if (!ownerDid) return null;
    if (!storage) return null;
    const record = await storage.getOrCreateKeyRecord(ownerDid);
    if (!record?.key) return null;
    if (requestedKeyId && record.keyId !== requestedKeyId) {
      return { key: null, keyId: requestedKeyId, reason: 'key_generation_mismatch' };
    }
    return {
      keyId: record.keyId,
      key: record.key,
      generation: record.generation ?? 1,
    };
  }

  async function unlockWithPasskeyPrf(_ownerDid) {
    // TODO v0.3: Separate navigator.credentials.get() with
    // extensions.prf.eval.first = SHA-256("elix-draft-prf-v1"), HKDF-SHA256
    // KEK derivation, and envelope unwrap via GET /api/v3/draft-keys.
    throw new DraftCryptoError('v03_key_sync_stubbed', 'Passkey PRF unlock is pending v0.3 key-envelope API');
  }

  async function unlockWithRecoveryCode(_ownerDid, _recoveryCode) {
    // TODO v0.3: Derive KEK via Argon2id (m=65536 KiB, t=3, p=1) in a lazy
    // hash-wasm chunk and unwrap recovery envelope from /api/v3/draft-keys.
    throw new DraftCryptoError('v03_key_sync_stubbed', 'Recovery Code unlock is pending v0.3 key-envelope API');
  }

  async function resetDraftKey(ownerDid) {
    // TODO v0.3: Increment generation on /api/v3/draft-keys and purge old
    // undecryptable server drafts before rotating local DK.
    if (!storage) throw new DraftCryptoError('storage_unavailable', 'Draft storage is unavailable');
    return storage.rotateKeyRecord(ownerDid);
  }

  async function deleteLocalKey(ownerDid) {
    if (!storage || !ownerDid) return;
    await storage.deleteKeyRecord(ownerDid);
  }

  return {
    getKey,
    unlockWithPasskeyPrf,
    unlockWithRecoveryCode,
    resetDraftKey,
    deleteLocalKey,
    isStub: true,
    todo: 'v0.3 cross-device DK sync (Passkey PRF + Recovery Code Argon2id + /api/v3/draft-keys)',
  };
}

function clonePlainMetadata(metadata) {
  if (!metadata || typeof metadata !== 'object' || Array.isArray(metadata)) {
    return {};
  }
  return structuredClone(metadata);
}

function randomToken(cryptoImpl) {
  const bytes = new Uint8Array(8);
  cryptoImpl.getRandomValues(bytes);
  return toBase64Url(bytes);
}

function assertWebCrypto(cryptoImpl) {
  if (!cryptoImpl?.subtle || !cryptoImpl?.getRandomValues) {
    throw new DraftCryptoError('webcrypto_unavailable', 'WebCrypto AES-GCM is required for drafts');
  }
}
