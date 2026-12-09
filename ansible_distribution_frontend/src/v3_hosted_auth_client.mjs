import { createRelayApiClient } from './relay_api_client.mjs';
import { buildTurnstileProof } from './v3_client_integrity.mjs';

/**
 * V3 Stateless Thin-Client API for Web Browser (Constitution V2.0).
 *
 * - Authentication relies strictly on Relay-issued `httpOnly` `elix_session`
 *   cookies (`credentials: 'include'`). Zero auth tokens or business data are
 *   stored in `localStorage`.
 * - Write operations (`submitV3HostedOp`, `createV3Board`) submit plain JSON
 *   to Relay, which verifies the session and server-signs canonical `did:elix`
 *   ops (`custody_class: "hosted_custody"`).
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
  turnstileToken,
  clientIntegrity,
  fetchImpl = globalThis.fetch,
}) {
  const integrity = clientIntegrity ?? buildTurnstileProof(turnstileToken);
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
  turnstileToken,
  clientIntegrity,
  fetchImpl = globalThis.fetch,
}) {
  const integrity = clientIntegrity ?? buildTurnstileProof(turnstileToken);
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

export async function submitV3HostedOp({
  relayBaseUrl,
  entityType,
  entityId,
  opType = 'insert',
  payload,
  opId,
  fetchImpl = globalThis.fetch,
}) {
  if (payload?.visibility === 'private') {
    throw new Error('private_content_not_relayable');
  }

  return createRelayApiClient({ relayBaseUrl, fetchImpl }).postJson(
    '/api/v3/ops',
    {
      ...(opId ? { op_id: opId } : {}),
      entity_type: entityType,
      ...(entityId ? { entity_id: entityId } : {}),
      op_type: opType,
      payload,
    },
    { authenticated: true },
  );
}

export async function createV3Board({
  relayBaseUrl,
  title,
  description = '',
  tags = [],
  minPostTier = V3_TRUST_TIERS.lv1SmsHuman,
  turnstileToken,
  clientIntegrity,
  fetchImpl = globalThis.fetch,
}) {
  const integrity = clientIntegrity ?? buildTurnstileProof(turnstileToken);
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
