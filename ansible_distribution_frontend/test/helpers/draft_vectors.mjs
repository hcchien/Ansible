
// Loader for Flutter's shared test vectors. Field names are accepted in the
// common snake_case / camelCase spellings so the fixture can be dropped in.
import assert from 'node:assert/strict';
import { webcrypto } from 'node:crypto';
import {
  buildDraftAadV03, buildDraftPlaintextV03, padDraftPlaintext, createAesGcmDraftCipher, toBase64Url,
} from '../../src/v3_draft_crypto.mjs';

const pick = (o, ...names) => {
  for (const n of names) if (o && o[n] !== undefined && o[n] !== null) return o[n];
  return undefined;
};
const hex = (b) => Buffer.from(b).toString('hex');
function bytesOf(v) {
  if (v === undefined) return undefined;
  if (typeof v === 'string' && /^[0-9a-f]*$/i.test(v) && v.length % 2 === 0 && v.length > 0) {
    return new Uint8Array(Buffer.from(v, 'hex'));
  }
  if (typeof v === 'string') return new Uint8Array(Buffer.from(v, 'base64url'));
  if (Array.isArray(v)) return Uint8Array.from(v);
  throw new Error('unsupported vector byte encoding');
}

export async function assertSharedDraftVectors(data) {
  const list = Array.isArray(data) ? data : pick(data, 'vectors', 'drafts', 'draft_vectors', 'cases', 'test_vectors');
  assert.ok(Array.isArray(list), 'shared vector file must contain a list of vectors');
  let checked = 0;
  for (const raw of list) {
    const v = { ...(Array.isArray(data) ? {} : (data.common ?? data.defaults ?? {})), ...raw };
    if (v.recovery_code || v.recoveryCode || v.type === 'recovery' || v.method === 'recovery_code') continue;
    const env = v.envelope ?? {};
    const plaintext = pick(v, 'plaintext', 'input', 'draft', 'plaintext_json_fields');
    const expectedPlain = pick(v, 'plaintext_hex', 'plaintextHex');
    const expectedPadded = pick(v, 'padded_hex', 'paddedHex', 'padded_plaintext_hex');
    const expectedAad = pick(v, 'aad_hex', 'aadHex');
    const expectedCt = pick(v, 'ciphertext_hex', 'ciphertextHex', 'ct_hex', 'ciphertext_and_tag_hex')
      ?? undefined;
    if (!plaintext || typeof plaintext !== 'object') {
      throw new Error('unrecognized shared draft vector: ' + Object.keys(raw).join(','));
    }
    const owner = pick(v, 'account_did', 'accountDid', 'account_id', 'owner_did', 'ownerDid', 'did');
    const draftId = pick(v, 'draft_id', 'draftId', 'id');
    const keyId = pick(v, 'key_id', 'keyId') ?? env.key_id;
    const kind = pick(v, 'kind') ?? 'post';
    const keyBytes = bytesOf(pick(v, 'key_hex', 'keyHex', 'key_bytes', 'dk_hex')) ?? bytesOf(pick(v, 'key', 'dk'));
    const nonce = v.nonce_hex || v.nonceHex ? bytesOf(v.nonce_hex ?? v.nonceHex) : bytesOf((env.nonce ?? v.nonce));
    const built = buildDraftPlaintextV03(plaintext);
    const bytes = new TextEncoder().encode(JSON.stringify(built));
    assert.equal(hex(bytes), expectedPlain?.toLowerCase());
    assert.equal(hex(padDraftPlaintext(bytes)), expectedPadded?.toLowerCase());
    assert.equal(hex(buildDraftAadV03({ ownerDid: owner, draftId, keyId, kind })), expectedAad?.toLowerCase());
    assert.ok(keyBytes && nonce, 'vector must include key and nonce');
    const key = await webcrypto.subtle.importKey('raw', keyBytes, { name: 'AES-GCM' }, false, ['encrypt', 'decrypt']);
    const cryptoImpl = { subtle: webcrypto.subtle, getRandomValues(a) { a.set(nonce); return a; } };
    const cipher = createAesGcmDraftCipher({ keyProvider: { async getKey() { return { key, keyId }; } }, cryptoImpl });
    const out = await cipher.encrypt(plaintext, { ownerDid: owner, draftId, kind });
    const ctHex = hex(Buffer.from(out.ciphertext, 'base64url'));
    if (expectedCt !== undefined) assert.equal(ctHex, String(expectedCt).toLowerCase());
    else {
      const ct = pick(env, 'ct') ?? pick(v, 'ct', 'ciphertext');
      assert.ok(ct, 'vector must include ciphertext');
      assert.equal(out.ciphertext, ct);
    }
    assert.equal(out.nonce, toBase64Url(nonce));
    checked += 1;
  }
  assert.ok(checked > 0, 'no draft vectors were checked');
}

