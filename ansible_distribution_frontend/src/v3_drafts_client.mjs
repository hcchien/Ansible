// V3 Server-Side E2EE Drafts API Client, Shared §6.1 States, §6.3 Error→UI Table,
// Size Validation, and Isolated Wire-Format Mapping.

import { createRelayApiClient } from './relay_api_client.mjs';
import { canonicalJson } from './web_publication_client.mjs';
import { DRAFT_CIPHER_ALG, DraftCryptoError } from './v3_draft_crypto.mjs';

const textEncoder = new TextEncoder();

export const DRAFT_LIMITS = Object.freeze({
  maxRequestBytes: 262_144, // 256 KiB
  warnRatio: 0.9,
  maxBodyCodePoints: 50_000,
  maxTitleCodePoints: 500,
  maxMetadataBytes: 8_192,
  maxMetadataDepth: 4,
  maxDraftsPerAccount: 100,
  maxKeepaliveBytes: 60_000, // stay safely under browser ~64 KiB keepalive cap
  retentionDays: 30,
  expiryWarnDays: 3,
  idempotencyTtlMs: 72 * 60 * 60 * 1000,
  excerptCodePoints: 200,
  defaultProtocolVersion: '3',
});

// Shared Web + Flutter §6.1 + v0.3 E2EE state machine names.
export const DRAFT_STATES = Object.freeze({
  editing: 'editing',
  saving: 'saving',
  saved: 'saved',
  offline: 'offline',
  saveFailed: 'saveFailed',
  authRequired: 'authRequired',
  locked: 'locked',
  undecryptable: 'undecryptable',
  conflict: 'conflict',
  publishing: 'publishing',
  publishUnknown: 'publishUnknown',
  publishFailed: 'publishFailed',
  published: 'published',
  discarding: 'discarding',
  discarded: 'discarded',
});

export function countCodePoints(value) {
  return [...String(value ?? '')].length;
}

export function extractExcerpt(body, maxCodePoints = DRAFT_LIMITS.excerptCodePoints) {
  const points = [...String(body ?? '')];
  if (points.length <= maxCodePoints) return points.join('');
  return points.slice(0, maxCodePoints).join('');
}

export function measureMetadataDepth(value, depth = 0) {
  if (!value || typeof value !== 'object') return depth;
  const children = Array.isArray(value) ? value : Object.values(value);
  if (children.length === 0) return depth + 1;
  let max = depth + 1;
  for (const child of children) {
    const next = measureMetadataDepth(child, depth + 1);
    if (next > max) max = next;
  }
  return max;
}

/**
 * Measures serialized request UTF-8 byte length (TextEncoder) and Unicode code
 * points for title/body/metadata. Warns at 90% of 256 KiB or 50,000 body chars.
 */
export function measureDraftSize(draft, serializedRequest = null) {
  const title = String(draft?.title ?? '');
  const body = String(draft?.body ?? '');
  const metadata = draft?.metadata && typeof draft.metadata === 'object' && !Array.isArray(draft.metadata)
    ? draft.metadata
    : {};
  const titleCodePoints = countCodePoints(title);
  const bodyCodePoints = countCodePoints(body);
  const metadataBytes = textEncoder.encode(JSON.stringify(metadata)).byteLength;
  const metadataDepth = measureMetadataDepth(metadata, 0);
  const rawJson = serializedRequest !== null
    ? (typeof serializedRequest === 'string' ? serializedRequest : JSON.stringify(serializedRequest))
    : JSON.stringify(draft ?? {});
  const bytes = textEncoder.encode(rawJson).byteLength;
  const byteRatio = bytes / DRAFT_LIMITS.maxRequestBytes;
  const bodyRatio = bodyCodePoints / DRAFT_LIMITS.maxBodyCodePoints;
  const ratio = Math.max(byteRatio, bodyRatio);

  const exceedsBytes = bytes > DRAFT_LIMITS.maxRequestBytes;
  const exceedsBody = bodyCodePoints > DRAFT_LIMITS.maxBodyCodePoints;
  const exceedsTitle = titleCodePoints > DRAFT_LIMITS.maxTitleCodePoints;
  const exceedsMetadataBytes = metadataBytes > DRAFT_LIMITS.maxMetadataBytes;
  const exceedsMetadataDepth = metadataDepth > DRAFT_LIMITS.maxMetadataDepth;

  return {
    bytes,
    maxBytes: DRAFT_LIMITS.maxRequestBytes,
    ratio,
    warnAt90: ratio >= DRAFT_LIMITS.warnRatio,
    exceedsBytes,
    bodyCodePoints,
    maxBodyCodePoints: DRAFT_LIMITS.maxBodyCodePoints,
    exceedsBody,
    titleCodePoints,
    exceedsTitle,
    metadataBytes,
    exceedsMetadataBytes,
    metadataDepth,
    exceedsMetadataDepth,
    valid: !(exceedsBytes || exceedsBody || exceedsTitle || exceedsMetadataBytes || exceedsMetadataDepth),
  };
}

/**
 * Client-side canonical equality comparison for draft content fields
 * (required because the server only stores E2EE ciphertext and cannot compare).
 * Compares kind, post_type, board_id, thread_id, parent_post_id, title, body,
 * and metadata (ignoring JSON key order).
 */
export function draftContentEqual(a, b) {
  if (!a || !b) return false;
  return canonicalJson(pickContentFields(a)) === canonicalJson(pickContentFields(b));
}

function pickContentFields(draft) {
  return {
    kind: draft.kind ?? 'post',
    post_type: draft.post_type ?? null,
    board_id: draft.board_id ?? null,
    thread_id: draft.thread_id ?? null,
    parent_post_id: draft.parent_post_id ?? null,
    title: String(draft.title ?? ''),
    body: String(draft.body ?? ''),
    metadata: draft.metadata && typeof draft.metadata === 'object' && !Array.isArray(draft.metadata)
      ? draft.metadata
      : {},
  };
}

export function isDraftBlank(draft) {
  return !String(draft?.title ?? '').trim() && !String(draft?.body ?? '').trim();
}

export function formatStrongEtag(revision) {
  return `"${Number(revision)}"`;
}

export function parseRetryAfterMs(value, nowMs = Date.now()) {
  if (value === undefined || value === null || value === '') return null;
  const numeric = Number(value);
  if (Number.isFinite(numeric) && numeric >= 0) {
    return Math.round(numeric * 1000);
  }
  const parsedDate = Date.parse(String(value));
  if (Number.isFinite(parsedDate)) {
    return Math.max(0, parsedDate - nowMs);
  }
  return null;
}

/**
 * Single-source §6.3 + Backend review + v0.3 E2EE Error code → UI mapping.
 *
 * Returns:
 * {
 *   code, status, state, retryable, stopSync, keepLocal, hideContent,
 *   action, messageKey, retryAfterMs, serverDraft, publishedEntityId
 * }
 */
export function mapDraftErrorToUi(error, { operation = 'save' } = {}) {
  const status = error?.status ?? 0;
  const code = error?.code ?? error?.body?.error ?? null;
  const retryAfterMs = parseRetryAfterMs(error?.headers?.retryAfter ?? error?.body?.retry_after);
  const serverDraft = error?.body?.draft ?? null;

  if (error instanceof DraftCryptoError || code === 'draft_key_locked') {
    if (code === 'undecryptable_key_mismatch' || code === 'decryption_failed' || code === 'invalid_plaintext_json') {
      return uiMapping({
        code, status, state: DRAFT_STATES.undecryptable,
        retryable: false, stopSync: true, keepLocal: true,
        action: 'save_as_new_or_reset_key', messageKey: 'draft.error.undecryptable',
      });
    }
    if (code === 'draft_key_locked') {
      return uiMapping({
        code, status, state: DRAFT_STATES.locked,
        retryable: false, stopSync: true, keepLocal: true,
        action: 'unlock_drafts', messageKey: 'draft.error.locked',
      });
    }
  }

  if (status === 401 || code === 'invalid_hosted_session') {
    return uiMapping({
      code: code ?? 'invalid_hosted_session', status: 401,
      state: DRAFT_STATES.authRequired,
      retryable: false, stopSync: true, keepLocal: true,
      action: 'reauthenticate', messageKey: 'draft.error.authRequired',
    });
  }

  if (status === 403 && code === 'draft_sync_not_enabled') {
    return uiMapping({
      code, status, state: DRAFT_STATES.editing,
      retryable: false, stopSync: true, keepLocal: true,
      action: 'open_sync_settings', messageKey: 'draft.error.syncOff',
    });
  }

  if (status === 403 && code === 'invalid_origin') {
    return uiMapping({
      code: 'invalid_origin', status: 403,
      state: DRAFT_STATES.saveFailed,
      retryable: false, stopSync: true, keepLocal: true,
      action: 'reload_or_relogin', messageKey: 'draft.error.invalidOrigin',
    });
  }

  if (status === 403 || code === 'missing_required_scope') {
    return uiMapping({
      code: code ?? 'missing_required_scope', status: 403,
      state: DRAFT_STATES.saveFailed,
      retryable: false, stopSync: true, keepLocal: true,
      action: 'none', messageKey: 'draft.error.missingScope',
    });
  }

  if (status === 404 || code === 'draft_not_found') {
    if (operation === 'delete') {
      return uiMapping({
        code: 'draft_not_found', status: 404,
        state: DRAFT_STATES.discarded,
        retryable: false, stopSync: true, keepLocal: false,
        action: 'none', messageKey: 'draft.status.discarded',
      });
    }
    return uiMapping({
      code: 'draft_not_found', status: 404,
      state: DRAFT_STATES.saveFailed,
      retryable: false, stopSync: true, keepLocal: true,
      action: 'save_as_new_or_discard', messageKey: 'draft.error.notFound',
    });
  }

  if (code === 'account_changed') {
    return uiMapping({
      code: 'account_changed', status: status || 409,
      state: DRAFT_STATES.authRequired,
      retryable: false, stopSync: true, keepLocal: true, hideContent: true,
      action: 'hide_and_switch_account', messageKey: 'draft.error.accountChanged',
    });
  }

  if (status === 412 || status === 428 || code === 'draft_revision_conflict' || code === 'draft_base_revision_required') {
    return uiMapping({
      code: code ?? (status === 428 ? 'draft_base_revision_required' : 'draft_revision_conflict'),
      status: status || 409,
      state: DRAFT_STATES.conflict,
      retryable: false, stopSync: true, keepLocal: true,
      action: 'resolve_conflict', messageKey: 'draft.error.conflict',
      serverDraft,
    });
  }

  if (code === 'draft_limit_reached') {
    return uiMapping({
      code: 'draft_limit_reached', status: 409,
      state: DRAFT_STATES.saveFailed,
      retryable: false, stopSync: true, keepLocal: true,
      action: 'manage_drafts', messageKey: 'draft.error.limitReached',
    });
  }

  if (code === 'idempotency_in_progress') {
    return uiMapping({
      code: 'idempotency_in_progress', status: 409,
      state: DRAFT_STATES.publishUnknown,
      retryable: true, stopSync: false, keepLocal: true,
      action: 'retry_same_key', messageKey: 'draft.error.publishInProgress',
      retryAfterMs,
    });
  }

  if (code === 'entity_exists') {
    return uiMapping({
      code: 'entity_exists', status: 409,
      state: DRAFT_STATES.publishFailed,
      retryable: false, stopSync: true, keepLocal: true,
      action: 'check_published_posts', messageKey: 'draft.error.entityExists',
    });
  }

  if (status === 410 && code === 'draft_published') {
    return uiMapping({
      code: 'draft_published', status: 410,
      state: DRAFT_STATES.published,
      retryable: false, stopSync: true, keepLocal: false,
      action: 'open_published_or_save_as_new', messageKey: 'draft.error.alreadyPublished',
      publishedEntityId: error?.body?.published_entity_id ?? null,
    });
  }

  if (status === 410 && code === 'draft_deleted') {
    return uiMapping({
      code: 'draft_deleted', status: 410,
      state: DRAFT_STATES.discarded,
      retryable: false, stopSync: true, keepLocal: true,
      action: 'save_as_new_or_discard', messageKey: 'draft.error.alreadyDeleted',
    });
  }

  if (status === 413 || code === 'draft_too_large') {
    return uiMapping({
      code: 'draft_too_large', status: 413,
      state: DRAFT_STATES.saveFailed,
      retryable: false, stopSync: true, keepLocal: true,
      action: 'trim_draft', messageKey: 'draft.error.tooLarge',
    });
  }

  if (status === 426 || code === 'upgrade_required') {
    return uiMapping({
      code: 'upgrade_required', status: 426,
      state: DRAFT_STATES.saveFailed,
      retryable: false, stopSync: true, keepLocal: true,
      action: 'reload_page', messageKey: 'draft.error.upgradeRequired',
    });
  }

  if (status === 429 || code === 'rate_limited') {
    return uiMapping({
      code: 'rate_limited', status: 429,
      state: operation === 'publish' ? DRAFT_STATES.publishFailed : DRAFT_STATES.saveFailed,
      retryable: true, stopSync: false, keepLocal: true,
      action: 'retry_after_backoff', messageKey: 'draft.error.rateLimited',
      retryAfterMs,
    });
  }

  if (
    status === 422 ||
    [
      'invalid_draft', 'invalid_draft_id', 'invalid_cursor',
      'invalid_idempotency_key', 'idempotency_key_reused',
      'expected_author_did_required', 'invalid_draft_envelope',
    ].includes(code)
  ) {
    const isKeyError = code === 'invalid_idempotency_key' || code === 'idempotency_key_reused';
    const isCursorError = code === 'invalid_cursor';
    return uiMapping({
      code: code ?? 'invalid_draft', status: 422,
      state: operation === 'publish' ? DRAFT_STATES.publishFailed : DRAFT_STATES.saveFailed,
      retryable: false, stopSync: !isCursorError, keepLocal: true,
      action: isKeyError ? 'check_published_posts' : isCursorError ? 'reload_first_page' : 'fix_or_save_as_new',
      messageKey: isKeyError ? 'draft.error.idempotencyKey' : 'draft.error.invalidDraft',
    });
  }

  if (
    operation === 'publish' &&
    status >= 400 && status < 500
  ) {
    const needsVerification = ['posting_requires_tier', 'posting_requires_attributes'].includes(code);
    return uiMapping({
      code: code ?? 'publish_rejected', status,
      state: DRAFT_STATES.publishFailed,
      retryable: false, stopSync: false, keepLocal: true,
      action: needsVerification ? 'start_verification' : 'review_and_retry',
      messageKey: needsVerification ? 'draft.error.needsVerification' : 'draft.error.publishFailed',
    });
  }

  // 5xx, timeout, or offline / network error
  const isOffline = status === 0 && (
    error?.name === 'TypeError' ||
    error?.name === 'AbortError' ||
    error?.code === 'network_unavailable' ||
    error?.code === 'timeout'
  );
  if (operation === 'publish') {
    return uiMapping({
      code: code ?? (isOffline ? 'network_unavailable' : 'server_error'),
      status,
      state: DRAFT_STATES.publishUnknown,
      retryable: true, stopSync: false, keepLocal: true,
      action: 'retry_same_key', messageKey: 'draft.error.publishUnknown',
      retryAfterMs,
    });
  }

  return uiMapping({
    code: code ?? (isOffline ? 'network_unavailable' : 'server_error'),
    status,
    state: isOffline ? DRAFT_STATES.offline : DRAFT_STATES.saveFailed,
    retryable: true, stopSync: false, keepLocal: true,
    action: 'retry_after_backoff', messageKey: isOffline ? 'draft.status.offline' : 'draft.error.saveFailed',
    retryAfterMs,
  });
}

function uiMapping(fields) {
  return {
    code: fields.code ?? null,
    status: fields.status ?? 0,
    state: fields.state,
    retryable: Boolean(fields.retryable),
    stopSync: Boolean(fields.stopSync),
    keepLocal: fields.keepLocal !== false,
    hideContent: Boolean(fields.hideContent),
    action: fields.action ?? 'none',
    messageKey: fields.messageKey ?? 'draft.error.saveFailed',
    retryAfterMs: fields.retryAfterMs ?? null,
    serverDraft: fields.serverDraft ?? null,
    publishedEntityId: fields.publishedEntityId ?? null,
  };
}


/** Parses GET/PUT /api/v3/draft-sync like Flutter V3DraftSyncSettings.fromJson. */
export function parseDraftSyncSettings(json) {
  const body = json && typeof json === 'object' ? json : {};
  let unset;
  if (typeof body.configured === 'boolean') {
    unset = body.configured === false;
  } else if ('enabled' in body && body.enabled === null) {
    unset = true;
  } else if (typeof body.enabled === 'boolean') {
    unset = body.enabled === false
      && body.consented_at == null
      && body.consent_version == null
      && body.updated_at == null;
  } else {
    const error = new Error('invalid_server_response');
    error.status = 502;
    error.code = 'invalid_server_response';
    throw error;
  }
  return {
    enabled: !unset && body.enabled === true,
    unset,
    configured: !unset,
    consentedAt: body.consented_at ?? null,
    consentVersion: body.consent_version ?? null,
  };
}

/**
 * Isolated V3 Drafts API Client.
 *
 * All wire-format mapping (E2EE envelope <-> plaintext Draft) lives in
 * toWireDraftPayload / fromWireDraft / fromWireDraftSummary so adjustments
 * when v0.3 finalizes stay confined to this module.
 */
export function createV3DraftsClient({
  relayBaseUrl,
  fetchImpl = globalThis.fetch,
  cipher,
  protocolVersion = DRAFT_LIMITS.defaultProtocolVersion,
} = {}) {
  if (!cipher || typeof cipher.encrypt !== 'function' || typeof cipher.decrypt !== 'function') {
    throw new TypeError('cipher with encrypt/decrypt is required');
  }
  const relay = createRelayApiClient({ relayBaseUrl, fetchImpl });

  function baseHeaders(extra = {}) {
    return {
      'x-ansible-protocol': String(protocolVersion),
      ...extra,
    };
  }

  async function toWireDraftPayload({ ownerDid, draft, baseRevision, deviceId }) {
    const draftId = String(draft.id).toLowerCase();
    const isReply = draft.kind === 'reply';
    const postType = isReply ? null : (draft.post_type ?? 'thread');
    const threadId = isReply ? (draft.thread_id ?? null) : null;
    const parentPostId = isReply ? (draft.parent_post_id ?? null) : null;
    const encrypted = await cipher.encrypt(
      {
        ...(postType != null ? { post_type: postType } : {}),
        ...(draft.board_id != null ? { board_id: draft.board_id } : {}),
        ...(threadId != null ? { thread_id: threadId } : {}),
        ...(parentPostId != null ? { parent_post_id: parentPostId } : {}),
        title: String(draft.title ?? ''),
        body: String(draft.body ?? ''),
        metadata: draft.metadata && typeof draft.metadata === 'object' ? draft.metadata : {},
        ...(draft.client_updated_at ? { client_updated_at: draft.client_updated_at } : {}),
        ...(deviceId ? { device_id: String(deviceId).slice(0, 128) } : {}),
      },
      { ownerDid, draftId, kind: isReply ? 'reply' : 'post' },
    );
    if (!encrypted?.ciphertext || !encrypted?.nonce || !encrypted?.keyId) {
      throw new DraftCryptoError('draft_key_locked', 'Draft key is not unlocked on this device');
    }
    const rev = Number(baseRevision ?? 0);
    // v0.3 §5.1 + Flutter: only kind, envelope, expected_author_did and
    // base_revision (new drafts) are cleartext. Backend creates key state from
    // envelope.key_id on the first PUT; no recovery envelope is required.
    return {
      kind: draft.kind ?? 'post',
      envelope: {
        v: 1,
        alg: encrypted.alg ?? DRAFT_CIPHER_ALG,
        key_id: encrypted.keyId,
        nonce: encrypted.nonce,
        ct: encrypted.ciphertext,
      },
      expected_author_did: ownerDid,
      ...(rev >= 1 ? {} : { base_revision: 0 }),
    };
  }

  async function fromWireDraft(wire, { ownerDid }) {
    if (!wire) return null;
    const draftId = String(wire.id).toLowerCase();
    let title = String(wire.title ?? '');
    let body = String(wire.body ?? '');
    let metadata = wire.metadata && typeof wire.metadata === 'object' && !Array.isArray(wire.metadata)
      ? structuredClone(wire.metadata)
      : {};
    let decryptError = null;
    let legacyCiphertext = false;
    const routingFields = ['post_type', 'board_id', 'thread_id', 'parent_post_id', 'client_updated_at', 'device_id'];
    const routing = {};
    for (const f of routingFields) routing[f] = wire[f] ?? null;
    const outerRouting = routingFields.some((f) => Object.prototype.hasOwnProperty.call(wire, f));

    const env = wire.envelope ?? (wire.ciphertext && wire.nonce
      ? { ct: wire.ciphertext, nonce: wire.nonce, key_id: wire.key_id, alg: wire.alg }
      : null);

    if (env) {
      try {
        const plain = await cipher.decrypt(
          {
            ciphertext: env.ct ?? env.ciphertext,
            nonce: env.nonce,
            keyId: env.key_id ?? env.keyId,
            alg: env.alg ?? DRAFT_CIPHER_ALG,
          },
          { ownerDid, draftId, kind: wire.kind === 'reply' ? 'reply' : 'post' },
        );
        title = plain.title;
        body = plain.body;
        metadata = plain.metadata;
        legacyCiphertext = plain.legacyCiphertext === true || outerRouting;
        // Authenticated ciphertext takes precedence over cleartext outer fields.
        for (const f of routingFields) {
          if (Object.prototype.hasOwnProperty.call(plain, f)) routing[f] = plain[f] ?? null;
        }
      } catch (error) {
        decryptError = error;
      }
    }

    return {
      id: draftId,
      kind: wire.kind ?? 'post',
      post_type: routing.post_type,
      board_id: routing.board_id,
      thread_id: routing.thread_id,
      parent_post_id: routing.parent_post_id,
      title,
      body,
      metadata,
      revision: Number(wire.revision ?? 1),
      client_updated_at: routing.client_updated_at,
      device_id: routing.device_id,
      created_at: wire.created_at ?? null,
      updated_at: wire.updated_at ?? null,
      expires_at: wire.expires_at ?? null,
      key_id: env?.key_id ?? env?.keyId ?? wire.key_id ?? null,
      decryptError,
      ...(legacyCiphertext ? { legacyCiphertext: true } : {}),
    };
  }

  async function fromWireDraftSummary(wire, { ownerDid }) {
    const full = await fromWireDraft(wire, { ownerDid });
    if (!full) return null;
    const excerpt = wire.body_excerpt !== undefined && !wire.envelope && !wire.ciphertext
      ? String(wire.body_excerpt)
      : extractExcerpt(full.body);
    return {
      id: full.id,
      kind: full.kind,
      post_type: full.post_type,
      board_id: full.board_id,
      thread_id: full.thread_id,
      parent_post_id: full.parent_post_id,
      title: full.title,
      body_excerpt: excerpt,
      revision: full.revision,
      updated_at: full.updated_at,
      expires_at: full.expires_at,
      key_id: full.key_id,
      decryptError: full.decryptError,
    };
  }

  async function listDrafts({
    ownerDid,
    kind,
    postType,
    boardId,
    threadId,
    parentPostId,
    limit = 20,
    cursor = null,
    signal,
  }) {
    // Routing fields are encrypted: send only pagination and filter locally.
    const params = new URLSearchParams();
    const filtered = Boolean(kind || postType || boardId || threadId || parentPostId);
    if (limit || filtered) {
      params.set('limit', String(filtered ? 50 : Math.min(50, Math.max(1, Number(limit) || 20))));
    }
    if (cursor) params.set('cursor', String(cursor));
    const query = params.toString();
    const response = await relay.getJson(`/api/v3/drafts${query ? `?${query}` : ''}`, {
      authenticated: true,
      headers: baseHeaders(),
      ...(signal ? { signal } : {}),
    });
    let drafts = (await Promise.all(
      (response?.drafts ?? []).map((item) => fromWireDraftSummary(item, { ownerDid })),
    )).filter(Boolean);
    let nextCursor = response?.next_cursor ?? null;
    if (!filtered) return { drafts, nextCursor };

    // An account holds at most 100 drafts; read further pages only when needed
    // so local filtering does not miss matches.
    const seen = new Set(cursor ? [String(cursor)] : []);
    for (let pages = 0; nextCursor && pages < 10; pages += 1) {
      if (seen.has(String(nextCursor))) break;
      seen.add(String(nextCursor));
      params.set('cursor', String(nextCursor));
      const page = await relay.getJson('/api/v3/drafts?' + params.toString(), {
        authenticated: true,
        headers: baseHeaders(),
        ...(signal ? { signal } : {}),
      });
      const more = await Promise.all(
        (page?.drafts ?? []).map((item) => fromWireDraftSummary(item, { ownerDid })),
      );
      drafts.push(...more.filter(Boolean));
      nextCursor = page?.next_cursor ?? null;
    }
    // Keep undecryptable entries so the caller can surface locked/undecryptable.
    drafts = drafts.filter((d) => d.decryptError || (
      (!kind || d.kind === kind)
      && (!postType || d.post_type === postType)
      && (!boardId || d.board_id === boardId)
      && (!threadId || d.thread_id === threadId)
      && (!parentPostId || d.parent_post_id === parentPostId)
    ));
    return { drafts, nextCursor };
  }

  // Fetches and decrypts every server draft. Any network or malformed response
  // aborts, so the caller never deletes drafts it could not read.
  async function getAllDrafts({ ownerDid, signal } = {}) {
    const all = [];
    const seenCursors = new Set();
    const seenIds = new Set();
    let cursor = null;
    do {
      const params = new URLSearchParams({ limit: '50' });
      if (cursor) params.set('cursor', String(cursor));
      const response = await relay.getJson('/api/v3/drafts?' + params.toString(), {
        authenticated: true,
        headers: baseHeaders(),
        ...(signal ? { signal } : {}),
      });
      if (!response || !Array.isArray(response.drafts)) {
        const error = new Error('invalid_server_response');
        error.code = 'invalid_server_response';
        throw error;
      }
      for (const item of response.drafts) {
        const id = String(item?.id ?? '').toLowerCase();
        if (!id) throw new Error('invalid_server_response');
        // The list may omit the envelope; fetch the full draft in that case.
        let wire = item;
        if (!item.envelope && !(item.ciphertext && item.nonce)) {
          const full = await relay.getJson('/api/v3/drafts/' + encodeURIComponent(id), {
            authenticated: true,
            withMeta: true,
            headers: baseHeaders(),
            ...(signal ? { signal } : {}),
          });
          wire = full?.body?.draft;
          if (!wire || String(wire.id ?? '').toLowerCase() !== id) throw new Error('invalid_server_response');
        }
        let draft = await fromWireDraft(wire, { ownerDid });
        if (!wire.envelope && !(wire.ciphertext && wire.nonce)) {
          draft = { ...draft, title: '', body: '', metadata: {}, decryptError: new DraftCryptoError('invalid_encrypted_payload', 'Missing encrypted draft') };
        }
        if (seenIds.has(id)) {
          const i = all.findIndex((d) => d.id === id);
          if (i >= 0 && draft.revision >= all[i].revision) all[i] = draft;
        } else {
          seenIds.add(id);
          all.push(draft);
        }
      }
      cursor = response.next_cursor ?? null;
      if (cursor) {
        if (seenCursors.has(String(cursor))) throw new Error('invalid_server_pagination');
        seenCursors.add(String(cursor));
      }
    } while (cursor);
    return all;
  }

  async function getDraft({ ownerDid, draftId, signal }) {
    const normalizedId = String(draftId).toLowerCase();
    const { body, headers } = await relay.getJson(
      `/api/v3/drafts/${encodeURIComponent(normalizedId)}`,
      {
        authenticated: true,
        withMeta: true,
        headers: baseHeaders(),
        ...(signal ? { signal } : {}),
      },
    );
    const draft = await fromWireDraft(body?.draft, { ownerDid });
    if (draft?.decryptError) throw draft.decryptError;
    return {
      draft,
      etag: headers.etag ?? (draft ? formatStrongEtag(draft.revision) : null),
    };
  }

  async function putDraft({
    ownerDid,
    draft,
    baseRevision = 0,
    etag = null,
    deviceId = null,
    keepalive = false,
    signal,
    preBuiltWireBody = null,
  }) {
    const normalizedId = String(draft.id).toLowerCase();
    const wireBody = preBuiltWireBody ?? await toWireDraftPayload({
      ownerDid,
      draft,
      baseRevision,
      deviceId,
    });
    // Never send a prebuilt or retried body that still carries cleartext routing fields.
    const allowed = new Set(['kind', 'envelope', 'expected_author_did', 'base_revision']);
    if (Object.keys(wireBody).some((k) => !allowed.has(k))) {
      const error = new Error('invalid_draft');
      error.status = 422;
      error.code = 'invalid_draft';
      throw error;
    }
    const size = measureDraftSize(draft, wireBody);
    if (!size.valid) {
      const error = new Error(size.exceedsBytes ? 'draft_too_large' : 'invalid_draft');
      error.status = size.exceedsBytes ? 413 : 422;
      error.code = size.exceedsBytes ? 'draft_too_large' : 'invalid_draft';
      error.size = size;
      throw error;
    }

    const extraHeaders = {};
    if (baseRevision >= 1) {
      extraHeaders['If-Match'] = etag || formatStrongEtag(baseRevision);
    }

    try {
      const { status, body, headers } = await relay.putJson(
        `/api/v3/drafts/${encodeURIComponent(normalizedId)}`,
        wireBody,
        {
          authenticated: true,
          withMeta: true,
          keepalive: Boolean(keepalive),
          headers: baseHeaders(extraHeaders),
          ...(signal ? { signal } : {}),
        },
      );
      const serverDraft = await fromWireDraft(body?.draft, { ownerDid });
      return {
        status,
        draft: serverDraft,
        etag: headers.etag ?? (serverDraft ? formatStrongEtag(serverDraft.revision) : null),
        wireBody,
        size,
      };
    } catch (error) {
      if (error?.body?.draft) {
        const decryptedConflict = await fromWireDraft(error.body.draft, { ownerDid }).catch(() => null);
        if (decryptedConflict) {
          error.body = { ...error.body, draft: decryptedConflict };
        }
      }
      throw error;
    }
  }

  async function deleteDraft({
    ownerDid,
    draftId,
    revision,
    etag = null,
    keepalive = false,
    signal,
  }) {
    const normalizedId = String(draftId).toLowerCase();
    const extraHeaders = {};
    if (etag || Number.isInteger(revision)) {
      extraHeaders['If-Match'] = etag || formatStrongEtag(revision);
    }
    // NOTE (Backend review §1.1 vs v0.2 §2.5 discrepancy):
    // v0.2 originally put expected_author_did in the DELETE query string,
    // but Backend review §1.1 requires it in the JSON body (never in URLs/logs),
    // matching DELETE /api/v3/content/:type/:id.
    try {
      const { status } = await relay.deleteJson(
        `/api/v3/drafts/${encodeURIComponent(normalizedId)}`,
        { expected_author_did: ownerDid },
        {
          authenticated: true,
          withMeta: true,
          keepalive: Boolean(keepalive),
          headers: baseHeaders(extraHeaders),
          ...(signal ? { signal } : {}),
        },
      );
      return { deleted: true, status };
    } catch (error) {
      if (error?.status === 404 || error?.code === 'draft_not_found') {
        return { deleted: true, status: 404, notFound: true };
      }
      if (error?.body?.draft) {
        const decryptedConflict = await fromWireDraft(error.body.draft, { ownerDid }).catch(() => null);
        if (decryptedConflict) {
          error.body = { ...error.body, draft: decryptedConflict };
        }
      }
      throw error;
    }
  }

  // Draft sync preference (/api/v3/draft-sync). Matches Flutter parity:
  // unset accounts are auto-enabled with PUT enabled:true, only_if_unset:true.
  // Explicit enabled:false stays off. 404 / errors propagate (fail closed).
  async function getDraftSyncPreference({ signal } = {}) {
    const body = await relay.getJson('/api/v3/draft-sync', {
      authenticated: true,
      headers: baseHeaders(),
      ...(signal ? { signal } : {}),
    });
    return parseDraftSyncSettings(body);
  }

  async function setDraftSyncPreference({
    ownerDid,
    enabled,
    consentVersion = 'v1',
    deleteEnvelopes = false,
    onlyIfUnset = false,
    signal,
  }) {
    const body = await relay.putJson('/api/v3/draft-sync', {
      enabled: Boolean(enabled),
      consent_version: consentVersion,
      expected_author_did: ownerDid,
      ...(!enabled && deleteEnvelopes ? { delete_envelopes: true } : {}),
      ...(onlyIfUnset ? { only_if_unset: true } : {}),
    }, {
      authenticated: true,
      headers: baseHeaders(),
      ...(signal ? { signal } : {}),
    });
    return parseDraftSyncSettings(body);
  }

  /**
   * Reads the preference and, only when the account never configured sync,
   * enables it with only_if_unset so a concurrent explicit disable is kept.
   */
  async function ensureDefaultDraftSync({ ownerDid, signal } = {}) {
    let settings = await getDraftSyncPreference({ signal });
    if (settings.unset) {
      settings = await setDraftSyncPreference({
        ownerDid,
        enabled: true,
        onlyIfUnset: true,
        signal,
      });
    }
    return settings;
  }

  return {
    listDrafts,
    getAllDrafts,
    getDraft,
    putDraft,
    deleteDraft,
    getDraftSyncPreference,
    setDraftSyncPreference,
    ensureDefaultDraftSync,
    toWireDraftPayload,
    fromWireDraft,
    fromWireDraftSummary,
  };
}
