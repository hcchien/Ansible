import { createRelayApiClient } from './relay_api_client.mjs';
import { buildRecaptchaProof } from './v3_client_integrity.mjs';

/**
 * V3 Stateless Thin-Client API for Web Browser (Constitution V2.0).
 *
 * - Authentication relies strictly on Relay-issued `httpOnly` `elix_session`
 *   cookies (`credentials: 'include'`). Zero auth tokens or business data are
 *   stored in `localStorage`.
 * - Write operations (`submitV3HostedOp`, `createV3Board`) submit plain JSON
 *   to Relay, which verifies the session and server-signs canonical `did:elix`
 *   publication snapshots (`custody_class: "hosted_custody"`).
 */

export const V3_TRUST_TIERS = Object.freeze({
  lv0Guest: 0,
  lv1SmsHuman: 1,
  lv2StrongHuman: 2,
});

export function meetsV3BoardTier(currentTrustTier, minTrustTier = 0) {
  const current = Number.isInteger(currentTrustTier) ? currentTrustTier : 0;
  const required = Number.isInteger(minTrustTier) ? minTrustTier : 0;
  return current >= required;
}

export async function registerV3HostedAccount({
  relayBaseUrl,
  handle,
  authMethod = 'passkey',
  authSubject,
  recaptchaToken,
  clientIntegrity,
  fetchImpl = globalThis.fetch,
}) {
  const integrity = clientIntegrity ?? buildRecaptchaProof(recaptchaToken);
  return createRelayApiClient({ relayBaseUrl, fetchImpl }).postJson(
    '/api/v3/auth/register',
    {
      handle,
      auth_method: authMethod,
      auth_subject: authSubject,
      client_type: 'web',
      client_integrity: integrity,
    },
    { authenticated: true },
  );
}

export async function loginV3HostedAccount({
  relayBaseUrl,
  authMethod = 'passkey',
  authSubject,
  recaptchaToken,
  clientIntegrity,
  fetchImpl = globalThis.fetch,
}) {
  const integrity = clientIntegrity ?? buildRecaptchaProof(recaptchaToken);
  return createRelayApiClient({ relayBaseUrl, fetchImpl }).postJson(
    '/api/v3/auth/login',
    {
      auth_method: authMethod,
      auth_subject: authSubject,
      client_type: 'web',
      client_integrity: integrity,
    },
    { authenticated: true },
  );
}

export function base64UrlToUint8Array(value) {
  const normalized = String(value ?? '').replace(/-/g, '+').replace(/_/g, '/');
  const padded = normalized.padEnd(normalized.length + ((4 - (normalized.length % 4)) % 4), '=');
  if (typeof Buffer === 'function') {
    return new Uint8Array(Buffer.from(padded, 'base64'));
  }
  const binary = globalThis.atob(padded);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i += 1) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}

export function arrayBufferToBase64Url(buffer) {
  const bytes = buffer instanceof Uint8Array ? buffer : new Uint8Array(buffer);
  let base64;
  if (typeof Buffer === 'function') {
    base64 = Buffer.from(bytes).toString('base64');
  } else {
    let binary = '';
    for (let i = 0; i < bytes.length; i += 1) {
      binary += String.fromCharCode(bytes[i]);
    }
    base64 = globalThis.btoa(binary);
  }
  return base64.replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

/**
 * Registers a V3 hosted account with a real WebAuthn Passkey.
 * Because the server omits `authenticatorAttachment`, the browser natively
 * offers both local FaceID/TouchID AND cross-device Hybrid Transport QR Code.
 */
export async function registerV3Passkey({
  relayBaseUrl,
  handle,
  label = 'Web Passkey',
  recaptchaToken,
  clientIntegrity,
  getClientIntegrity,
  fetchImpl = globalThis.fetch,
  credentialsApi = globalThis.navigator?.credentials,
}) {
  if (!credentialsApi || typeof credentialsApi.create !== 'function') {
    throw new Error('webauthn_not_supported');
  }

  const client = createRelayApiClient({ relayBaseUrl, fetchImpl });
  const options = await client.postJson(
    '/api/v3/auth/passkey/register/options',
    { handle },
    { authenticated: true },
  );

  const pk = options?.publicKey;
  if (!options?.challenge_id || !pk?.challenge || !pk?.user?.id) {
    throw new Error('invalid_passkey_options');
  }

  const publicKey = {
    ...pk,
    challenge: base64UrlToUint8Array(pk.challenge),
    user: {
      ...pk.user,
      id: base64UrlToUint8Array(pk.user.id),
    },
    excludeCredentials: Array.isArray(pk.excludeCredentials)
      ? pk.excludeCredentials.map((cred) => ({
          ...cred,
          id: base64UrlToUint8Array(cred.id),
        }))
      : [],
  };

  const created = await credentialsApi.create({ publicKey });
  if (!created || !created.response) {
    throw new Error('passkey_creation_cancelled');
  }

  const transports = typeof created.response.getTransports === 'function'
    ? created.response.getTransports()
    : ['hybrid', 'internal'];

  const credential = {
    id: created.id ?? arrayBufferToBase64Url(created.rawId),
    rawId: arrayBufferToBase64Url(created.rawId),
    type: created.type ?? 'public-key',
    response: {
      attestationObject: arrayBufferToBase64Url(created.response.attestationObject),
      clientDataJSON: arrayBufferToBase64Url(created.response.clientDataJSON),
      transports,
    },
  };

  const integrity = getClientIntegrity
    ? await getClientIntegrity()
    : clientIntegrity ?? buildRecaptchaProof(recaptchaToken);
  return client.postJson(
    '/api/v3/auth/passkey/register/verify',
    {
      challenge_id: options.challenge_id,
      credential,
      label,
      client_type: 'web',
      client_integrity: integrity,
    },
    { authenticated: true },
  );
}

/**
 * Signs in with a real WebAuthn Passkey.
 * When `handle` is omitted, `allowCredentials` is empty so the browser natively
 * presents discoverable Passkeys (FaceID/TouchID) and cross-device Hybrid QR.
 */
export async function loginV3Passkey({
  relayBaseUrl,
  handle,
  recaptchaToken,
  clientIntegrity,
  getClientIntegrity,
  fetchImpl = globalThis.fetch,
  credentialsApi = globalThis.navigator?.credentials,
}) {
  if (!credentialsApi || typeof credentialsApi.get !== 'function') {
    throw new Error('webauthn_not_supported');
  }

  const client = createRelayApiClient({ relayBaseUrl, fetchImpl });
  const options = await client.postJson(
    '/api/v3/auth/passkey/login/options',
    handle ? { handle } : {},
    { authenticated: true },
  );

  const pk = options?.publicKey;
  if (!options?.challenge_id || !pk?.challenge) {
    throw new Error('invalid_passkey_options');
  }

  const publicKey = {
    ...pk,
    challenge: base64UrlToUint8Array(pk.challenge),
    allowCredentials: Array.isArray(pk.allowCredentials)
      ? pk.allowCredentials.map((cred) => ({
          ...cred,
          id: base64UrlToUint8Array(cred.id),
        }))
      : [],
  };

  const assertion = await credentialsApi.get({ publicKey });
  if (!assertion || !assertion.response) {
    throw new Error('passkey_assertion_cancelled');
  }

  const credential = {
    id: assertion.id ?? arrayBufferToBase64Url(assertion.rawId),
    rawId: arrayBufferToBase64Url(assertion.rawId),
    type: assertion.type ?? 'public-key',
    response: {
      authenticatorData: arrayBufferToBase64Url(assertion.response.authenticatorData),
      clientDataJSON: arrayBufferToBase64Url(assertion.response.clientDataJSON),
      signature: arrayBufferToBase64Url(assertion.response.signature),
      ...(assertion.response.userHandle
        ? { userHandle: arrayBufferToBase64Url(assertion.response.userHandle) }
        : {}),
    },
  };

  const integrity = getClientIntegrity
    ? await getClientIntegrity()
    : clientIntegrity ?? buildRecaptchaProof(recaptchaToken);
  return client.postJson(
    '/api/v3/auth/passkey/login/verify',
    {
      challenge_id: options.challenge_id,
      credential,
      client_type: 'web',
      client_integrity: integrity,
    },
    { authenticated: true },
  );
}

/**
 * Cryptographically verified Email OTP start/verify (requires server mailer;
 * fails closed with 503 when unconfigured — never allows passwordless email
 * impersonation).
 */
export async function startV3EmailOtp({
  relayBaseUrl,
  email,
  purpose = 'login',
  handle,
  recaptchaToken,
  clientIntegrity,
  fetchImpl = globalThis.fetch,
}) {
  const integrity = clientIntegrity ?? buildRecaptchaProof(recaptchaToken);
  return createRelayApiClient({ relayBaseUrl, fetchImpl }).postJson(
    '/api/v3/auth/email/start',
    {
      email,
      purpose,
      ...(handle ? { handle } : {}),
      client_integrity: integrity,
    },
    { authenticated: true },
  );
}

export async function verifyV3EmailOtp({
  relayBaseUrl,
  challengeId,
  email,
  code,
  purpose = 'login',
  recaptchaToken,
  clientIntegrity,
  fetchImpl = globalThis.fetch,
}) {
  const integrity = clientIntegrity ?? buildRecaptchaProof(recaptchaToken);
  return createRelayApiClient({ relayBaseUrl, fetchImpl }).postJson(
    '/api/v3/auth/email/verify',
    {
      challenge_id: challengeId,
      email,
      code,
      purpose,
      client_type: 'web',
      client_integrity: integrity,
    },
    { authenticated: true },
  );
}

export async function fetchV3CurrentAccount({
  relayBaseUrl,
  fetchImpl = globalThis.fetch,
}) {
  return createRelayApiClient({ relayBaseUrl, fetchImpl }).getJson('/api/v3/auth/me', {
    authenticated: true,
  });
}

export async function logoutV3Session({
  relayBaseUrl,
  fetchImpl = globalThis.fetch,
}) {
  return createRelayApiClient({ relayBaseUrl, fetchImpl }).postJson(
    '/api/v3/auth/logout',
    {},
    { authenticated: true },
  );
}

export async function writeV3Content({
  relayBaseUrl, entityType, entityId, action = 'insert', payload = {},
  expectedRevision, expectedAuthorDid, idempotencyKey, draftId, draftRevision,
  protocolVersion, withMeta = false, signal, fetchImpl = globalThis.fetch,
}) {
  if (payload?.visibility === 'private') throw new Error('private_content_not_relayable');
  const hasDraftId = draftId !== undefined && draftId !== null && draftId !== '';
  const hasDraftRev = draftRevision !== undefined && draftRevision !== null;
  if (hasDraftId !== hasDraftRev) {
    throw new Error('draft_id_and_revision_must_be_paired');
  }
  const client = createRelayApiClient({ relayBaseUrl, fetchImpl });
  const headers = {};
  if (idempotencyKey) headers['Idempotency-Key'] = String(idempotencyKey);
  if (protocolVersion) headers['x-ansible-protocol'] = String(protocolVersion);
  const options = {
    authenticated: true,
    ...(Object.keys(headers).length ? { headers } : {}),
    ...(withMeta ? { withMeta: true } : {}),
    ...(signal ? { signal } : {}),
  };
  if (action === 'insert') {
    return client.postJson('/api/v3/content', {
      ...(expectedAuthorDid ? { expected_author_did: expectedAuthorDid } : {}),
      ...(hasDraftId ? { draft_id: String(draftId).toLowerCase(), draft_revision: Number(draftRevision) } : {}),
      entity_type: entityType, ...(entityId ? { entity_id: entityId } : {}), payload,
    }, options);
  }
  if (!entityId) throw new Error('entity_id_required');
  const path = `/api/v3/content/${encodeURIComponent(entityType)}/${encodeURIComponent(entityId)}`;
  const body = { payload, ...(expectedRevision != null ? { expected_revision: expectedRevision } : {}) };
  if (action === 'update') return client.patchJson(path, body, options);
  if (action === 'delete') return client.deleteJson(path, body, options);
  throw new Error('invalid_content_action');
}

// Transitional source-level alias; it uses CRUD, never the /ops endpoint.
export function submitV3HostedOp({ opType = 'insert', ...options }) {
  return writeV3Content({ ...options, action: opType });
}

export async function createV3Board({
  relayBaseUrl,
  title,
  description = '',
  tags = [],
  minPostTier = V3_TRUST_TIERS.lv1SmsHuman,
  recaptchaToken,
  clientIntegrity,
  fetchImpl = globalThis.fetch,
}) {
  const integrity = clientIntegrity ?? buildRecaptchaProof(recaptchaToken);
  return createRelayApiClient({ relayBaseUrl, fetchImpl }).postJson(
    '/api/v3/boards',
    {
      title,
      description,
      tags,
      min_post_tier: minPostTier,
      client_integrity: integrity,
    },
    { authenticated: true },
  );
}

/**
 * Single-server V3 Read Plane helpers (same base URL as Write & Auth Plane).
 */
export async function fetchV3Explore({
  apiBaseUrl,
  cursor,
  limit = 50,
  sort = 'chronological',
  minTrustTier = 0,
  fetchImpl = globalThis.fetch,
}) {
  const params = new URLSearchParams({
    limit: String(limit),
    sort,
    min_trust_tier: String(minTrustTier),
  });
  if (cursor != null) params.set('cursor', String(cursor));
  return createRelayApiClient({ relayBaseUrl: apiBaseUrl, fetchImpl }).getJson(
    `/api/v1/explore?${params.toString()}`,
  );
}

export async function fetchV3BoardFeed({
  apiBaseUrl,
  boardId,
  cursor,
  limit = 50,
  sort = 'chronological',
  minTrustTier = 0,
  fetchImpl = globalThis.fetch,
}) {
  const params = new URLSearchParams({
    board_id: boardId,
    limit: String(limit),
    sort,
    min_trust_tier: String(minTrustTier),
  });
  if (cursor != null) params.set('cursor', String(cursor));
  return createRelayApiClient({ relayBaseUrl: apiBaseUrl, fetchImpl }).getJson(
    `/api/v1/board-feed?${params.toString()}`,
  );
}

export async function fetchV3Thread({
  apiBaseUrl,
  threadId,
  cursor,
  limit = 100,
  minTrustTier = 0,
  fetchImpl = globalThis.fetch,
}) {
  const params = new URLSearchParams({
    limit: String(limit),
    min_trust_tier: String(minTrustTier),
  });
  if (cursor != null) params.set('cursor', String(cursor));
  return createRelayApiClient({ relayBaseUrl: apiBaseUrl, fetchImpl }).getJson(
    `/api/v1/thread/${encodeURIComponent(threadId)}?${params.toString()}`,
  );
}

export async function fetchV3BoardAuditLog({
  apiBaseUrl,
  boardId,
  limit = 50,
  fetchImpl = globalThis.fetch,
}) {
  const params = new URLSearchParams({ limit: String(limit) });
  return createRelayApiClient({ relayBaseUrl: apiBaseUrl, fetchImpl }).getJson(
    `/api/v1/boards/${encodeURIComponent(boardId)}/audit-log?${params.toString()}`,
  );
}
