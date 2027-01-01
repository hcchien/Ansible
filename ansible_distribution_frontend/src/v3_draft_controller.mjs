// V3 Draft Lifecycle Controller — §6.1–§6.3 + v0.3 E2EE states.
// Manages autosave (350ms local / 1.5s server / 10s maxWait / IME guard),
// single in-flight PUT with frozen snapshot, keepalive flush, multi-tab
// Web Locks + BroadcastChannel, restore & conflict compare, logout protection,
// and idempotent publish with persistent Idempotency-Key.

import {
  DRAFT_LIMITS,
  DRAFT_STATES,
  draftContentEqual,
  formatStrongEtag,
  isDraftBlank,
  mapDraftErrorToUi,
  measureDraftSize,
} from './v3_drafts_client.mjs';
import { writeV3Content } from './v3_hosted_auth_client.mjs';

export const AUTOSAVE_TIMINGS = Object.freeze({
  localDebounceMs: 350,
  serverDebounceMs: 1500,
  serverMaxWaitMs: 10_000,
  logoutFlushTimeoutMs: 3000,
  publishMaxAutoRetries: 3,
  baseRetryDelayMs: 500,
  maxRetryDelayMs: 8000,
});

export function createV3DraftController({
  ownerDid,
  draftsClient,
  storage,
  keyProvider = null,
  relayBaseUrl = '',
  fetchImpl = globalThis.fetch,
  publishFn = writeV3Content,
  cryptoImpl = globalThis.crypto,
  locksApi = globalThis.navigator?.locks ?? null,
  BroadcastChannelCtor = globalThis.BroadcastChannel ?? null,
  deviceId = null,
  timings = {},
  now = () => Date.now(),
  random = () => Math.random(),
  setTimer = globalThis.setTimeout.bind(globalThis),
  clearTimer = globalThis.clearTimeout.bind(globalThis),
  onStateChange = () => {},
  // HC decision: E2EE draft sync is ON by default. Only an explicit opt-out
  // (server preference enabled:false or local turn-off) disables uploads.
  syncEnabled = true,
} = {}) {
  const cfg = { ...AUTOSAVE_TIMINGS, ...timings };
  let currentOwnerDid = ownerDid ?? null;
  let active = null; // active composer draft session
  let composing = false;
  let localTimer = null;
  let serverTimer = null;
  let serverMaxWaitTimer = null;
  let retryTimer = null;
  let inFlightPut = null;
  let lockRelease = null;
  let lockDraftKey = null;
  let channel = null;
  let syncAllowed = syncEnabled !== false;
  let syncPreferenceKnown = true;

  if (typeof BroadcastChannelCtor === 'function') {
    try {
      channel = new BroadcastChannelCtor('elix-drafts');
      channel.onmessage = (event) => handleBroadcast(event?.data);
    } catch {
      channel = null;
    }
  }

  function newUuid() {
    if (typeof cryptoImpl?.randomUUID === 'function') {
      return cryptoImpl.randomUUID().toLowerCase();
    }
    const bytes = new Uint8Array(16);
    cryptoImpl.getRandomValues(bytes);
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    const hex = [...bytes].map((b) => b.toString(16).padStart(2, '0')).join('');
    return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
  }

  function emit() {
    onStateChange(getSnapshot());
  }

  function getSnapshot() {
    if (!active) {
      return {
        ownerDid: currentOwnerDid,
        draft: null,
        state: null,
        localPersisted: true,
        readOnlyLock: false,
        size: null,
        conflict: null,
        errorUi: null,
        publishState: null,
        expiringSoon: false,
      };
    }
    return {
      ownerDid: active.ownerDid,
      draft: structuredClone(active.draft),
      state: active.state,
      localPersisted: active.localPersisted,
      readOnlyLock: active.readOnlyLock,
      size: active.size,
      conflict: active.conflict ? structuredClone(active.conflict) : null,
      errorUi: active.errorUi ? { ...active.errorUi } : null,
      publishState: active.publishState ? structuredClone(active.publishState) : null,
      expiringSoon: isExpiringSoon(active.draft.expires_at, now()),
    };
  }

  function broadcast(type, payload = {}) {
    if (!channel) return;
    // Security invariant: BroadcastChannel carries ONLY id, revision, and event type — NEVER content.
    try {
      channel.postMessage({
        type,
        ownerDid: payload.ownerDid ?? currentOwnerDid,
        draftId: payload.draftId ?? active?.draft?.id ?? null,
        revision: payload.revision ?? active?.baseRevision ?? null,
      });
    } catch {
      // Ignore closed channel errors.
    }
  }

  function handleBroadcast(msg) {
    if (!msg || typeof msg !== 'object') return;
    if (msg.type === 'logout' || msg.type === 'account_changed') {
      if (!msg.ownerDid || msg.ownerDid === currentOwnerDid) {
        handleAccountSwitch(null);
      }
      return;
    }
    if (!active || msg.ownerDid !== active.ownerDid || msg.draftId !== active.draft.id) return;
    if (msg.type === 'deleted') {
      cancelTimers();
      active.state = DRAFT_STATES.discarded;
      active.dirty = false;
      emit();
    } else if (msg.type === 'published') {
      cancelTimers();
      active.state = DRAFT_STATES.published;
      active.dirty = false;
      emit();
    } else if (msg.type === 'saved' && Number.isInteger(msg.revision) && msg.revision > active.baseRevision) {
      active.remoteRevisionHint = msg.revision;
      emit();
    }
  }

  async function acquireEditLock(did, draftId, { steal = false } = {}) {
    releaseEditLock();
    if (!locksApi || typeof locksApi.request !== 'function' || !did || !draftId) {
      return true;
    }
    const lockName = `elix-draft:${did}:${draftId}`;
    lockDraftKey = lockName;
    return new Promise((resolve) => {
      let settled = false;
      const done = (acquired) => {
        if (settled) return;
        settled = true;
        resolve(acquired);
      };
      locksApi.request(
        lockName,
        steal ? { steal: true } : { ifAvailable: true },
        (lock) => {
          if (!lock) {
            done(false);
            return;
          }
          done(true);
          return new Promise((release) => {
            lockRelease = release;
          });
        },
      ).catch(() => done(true));
    });
  }

  function releaseEditLock() {
    if (lockRelease) {
      const fn = lockRelease;
      lockRelease = null;
      lockDraftKey = null;
      fn();
    }
  }

  function cancelTimers() {
    if (localTimer) { clearTimer(localTimer); localTimer = null; }
    if (serverTimer) { clearTimer(serverTimer); serverTimer = null; }
    if (serverMaxWaitTimer) { clearTimer(serverMaxWaitTimer); serverMaxWaitTimer = null; }
    if (retryTimer) { clearTimer(retryTimer); retryTimer = null; }
  }

  /**
   * Opens a composer draft session (new or existing) and acquires the multi-tab edit lock.
   */
  async function openDraft({
    id = null,
    kind = 'post',
    postType = 'thread',
    boardId = null,
    threadId = null,
    parentPostId = null,
    title = '',
    body = '',
    metadata = {},
    baseRevision = 0,
    etag = null,
    expiresAt = null,
    updatedAt = null,
    dirty = false,
  } = {}) {
    cancelTimers();
    const did = currentOwnerDid;
    const draftId = (id ? String(id) : newUuid()).toLowerCase();
    const locked = did ? await acquireEditLock(did, draftId) : true;

    const draft = {
      id: draftId,
      kind,
      post_type: kind === 'reply' ? null : postType,
      board_id: boardId ?? null,
      thread_id: kind === 'reply' ? (threadId ?? null) : null,
      parent_post_id: kind === 'reply' ? (parentPostId ?? null) : null,
      title: String(title ?? ''),
      body: String(body ?? ''),
      metadata: metadata && typeof metadata === 'object' && !Array.isArray(metadata)
        ? structuredClone(metadata)
        : {},
      expires_at: expiresAt ?? null,
      updated_at: updatedAt ?? null,
    };

    const size = measureDraftSize(draft);
    active = {
      ownerDid: did,
      draft,
      baseRevision: Number(baseRevision ?? 0),
      etag: etag ?? (baseRevision >= 1 ? formatStrongEtag(baseRevision) : null),
      localVersion: 1,
      lastSyncedContent: baseRevision >= 1 && !dirty ? structuredClone(draft) : null,
      dirty: Boolean(dirty),
      state: baseRevision >= 1 && !dirty ? DRAFT_STATES.saved : DRAFT_STATES.editing,
      localPersisted: true,
      readOnlyLock: !locked,
      size,
      conflict: null,
      errorUi: null,
      publishState: null,
      frozenRetryWireBody: null,
      retryAttempt: 0,
      remoteRevisionHint: null,
    };
    emit();
    return getSnapshot();
  }

  /**
   * Restores a draft by showing local copy first, then reconciling with server.
   */
  async function restoreDraft({ draftId, filter = {} } = {}) {
    const did = currentOwnerDid;
    if (!did) return null;

    // 1. Show local copy first if present
    let localCopy = null;
    if (storage) {
      if (draftId) {
        localCopy = await storage.getDraft(did, draftId).catch(() => null);
      } else {
        const allLocal = await storage.listDrafts(did).catch(() => []);
        localCopy = allLocal.find((d) => matchesFilter(d, filter)) ?? null;
      }
    }

    if (localCopy) {
      await openDraft({
        id: localCopy.id,
        kind: localCopy.kind,
        postType: localCopy.post_type,
        boardId: localCopy.board_id,
        threadId: localCopy.thread_id,
        parentPostId: localCopy.parent_post_id,
        title: localCopy.title,
        body: localCopy.body,
        metadata: localCopy.metadata,
        baseRevision: localCopy.base_revision,
        etag: localCopy.etag,
        expiresAt: localCopy.expires_at,
        updatedAt: localCopy.updated_at,
        dirty: localCopy.dirty,
      });
    }

    // 2. Fetch server candidate(s) and full draft via GET /api/v3/drafts/:id
    if (!draftsClient) return getSnapshot();

    let targetId = draftId ?? localCopy?.id ?? null;
    let candidates = [];
    if (!targetId) {
      try {
        const listRes = await draftsClient.listDrafts({
          ownerDid: did,
          kind: filter.kind,
          postType: filter.postType,
          boardId: filter.boardId,
          threadId: filter.threadId,
          parentPostId: filter.parentPostId,
          limit: 20,
        });
        candidates = listRes.drafts;
        if (candidates.length > 1) {
          // Multiple drafts for the same target — let caller present a picker.
          return { ...getSnapshot(), candidates };
        }
        if (candidates.length === 1) {
          if (candidates[0].decryptError) {
            const ui = mapDraftErrorToUi(candidates[0].decryptError, { operation: 'restore' });
            await openDraft({
              id: candidates[0].id,
              kind: candidates[0].kind,
              postType: candidates[0].post_type,
              boardId: candidates[0].board_id,
              threadId: candidates[0].thread_id,
              parentPostId: candidates[0].parent_post_id,
              baseRevision: candidates[0].revision,
              expiresAt: candidates[0].expires_at,
            });
            active.state = ui.state;
            active.errorUi = ui;
            emit();
            return getSnapshot();
          }
          targetId = candidates[0].id;
        }
      } catch (error) {
        if (active) {
          active.errorUi = mapDraftErrorToUi(error, { operation: 'restore' });
          if (active.errorUi.state === DRAFT_STATES.authRequired || active.errorUi.state === DRAFT_STATES.locked) {
            active.state = active.errorUi.state;
          }
          emit();
        }
        return getSnapshot();
      }
    }

    if (!targetId) return getSnapshot();

    try {
      const { draft: serverDraft, etag } = await draftsClient.getDraft({
        ownerDid: did,
        draftId: targetId,
      });
      if (currentOwnerDid !== did) return null; // Account switched mid-request

      if (!localCopy) {
        await openDraft({
          id: serverDraft.id,
          kind: serverDraft.kind,
          postType: serverDraft.post_type,
          boardId: serverDraft.board_id,
          threadId: serverDraft.thread_id,
          parentPostId: serverDraft.parent_post_id,
          title: serverDraft.title,
          body: serverDraft.body,
          metadata: serverDraft.metadata,
          baseRevision: serverDraft.revision,
          etag,
          expiresAt: serverDraft.expires_at,
          updatedAt: serverDraft.updated_at,
          dirty: false,
        });
        markLegacyForMigration(active, serverDraft);
        await persistLocal(active);
        return getSnapshot();
      }

      // Reconcile local vs server per §6.2.5
      if (draftContentEqual(localCopy, serverDraft)) {
        active.baseRevision = serverDraft.revision;
        active.etag = etag;
        active.dirty = false;
        active.state = DRAFT_STATES.saved;
        active.lastSyncedContent = structuredClone(serverDraft);
        active.draft.expires_at = serverDraft.expires_at;
        active.draft.updated_at = serverDraft.updated_at;
        await persistLocal(active);
      } else if (!localCopy.dirty && serverDraft.revision > localCopy.base_revision) {
        active.draft = {
          ...active.draft,
          title: serverDraft.title,
          body: serverDraft.body,
          metadata: structuredClone(serverDraft.metadata ?? {}),
          expires_at: serverDraft.expires_at,
          updated_at: serverDraft.updated_at,
        };
        active.baseRevision = serverDraft.revision;
        active.etag = etag;
        active.dirty = false;
        active.state = DRAFT_STATES.saved;
        active.lastSyncedContent = structuredClone(serverDraft);
        await persistLocal(active);
      } else if (localCopy.dirty && serverDraft.revision === localCopy.base_revision) {
        active.dirty = true;
        active.state = DRAFT_STATES.editing;
        scheduleServerSave();
      } else {
        // Both modified -> conflict UI
        active.state = DRAFT_STATES.conflict;
        active.conflict = {
          localDraft: structuredClone(active.draft),
          serverDraft: structuredClone(serverDraft),
          serverEtag: etag,
        };
      }
      markLegacyForMigration(active, serverDraft);
      emit();
      return getSnapshot();
    } catch (error) {
      if (currentOwnerDid !== did) return null;
      const ui = mapDraftErrorToUi(error, { operation: 'restore' });
      if (active) {
        active.errorUi = ui;
        if (
          ui.state === DRAFT_STATES.locked ||
          ui.state === DRAFT_STATES.undecryptable ||
          ui.state === DRAFT_STATES.authRequired ||
          ui.state === DRAFT_STATES.published ||
          ui.state === DRAFT_STATES.discarded
        ) {
          active.state = ui.state;
        }
        emit();
      }
      return getSnapshot();
    }
  }

  /**
   * Records a user edit, updates size metrics, schedules 350ms local save and
   * 1.5s/10s server autosave (unless composing IME or read-only locked).
   */
  function updateDraft(patch) {
    if (!active) return null;
    if (active.readOnlyLock || active.state === DRAFT_STATES.publishing || active.state === DRAFT_STATES.publishUnknown) {
      return getSnapshot();
    }

    const next = {
      ...active.draft,
      ...(patch.title !== undefined ? { title: String(patch.title) } : {}),
      ...(patch.body !== undefined ? { body: String(patch.body) } : {}),
      ...(patch.board_id !== undefined ? { board_id: patch.board_id } : {}),
      ...(patch.post_type !== undefined && active.draft.kind === 'post' ? { post_type: patch.post_type } : {}),
      // Preserve unknown metadata keys!
      ...(patch.metadata !== undefined
        ? { metadata: { ...(active.draft.metadata ?? {}), ...patch.metadata } }
        : {}),
    };

    active.draft = next;
    active.localVersion += 1;
    active.dirty = true;
    active.frozenRetryWireBody = null;
    active.size = measureDraftSize(next);
    if (active.state !== DRAFT_STATES.conflict) {
      active.state = DRAFT_STATES.editing;
      active.errorUi = null;
    }
    // User edited after a deterministic publishFailed -> clear old idempotency key
    if (active.publishState && active.publishState.canRotateKey) {
      active.publishState = null;
    }

    scheduleLocalSave();
    if (!composing && active.state !== DRAFT_STATES.conflict) {
      scheduleServerSave();
    }
    emit();
    return getSnapshot();
  }

  function setComposing(isComposing) {
    composing = Boolean(isComposing);
    if (composing) {
      // Never send server PUT during IME composition
      if (serverTimer) { clearTimer(serverTimer); serverTimer = null; }
      return;
    }
    // compositionend: restart server debounce timer if dirty
    if (active?.dirty && active.state !== DRAFT_STATES.conflict && !active.readOnlyLock) {
      scheduleServerSave();
    }
  }

  function scheduleLocalSave() {
    if (!storage || !active) return;
    if (localTimer) clearTimer(localTimer);
    const expectedVersion = active.localVersion;
    const expectedDid = active.ownerDid;
    const expectedId = active.draft.id;
    localTimer = setTimer(() => {
      localTimer = null;
      if (!active || active.ownerDid !== expectedDid || active.draft.id !== expectedId) return;
      if (active.localVersion < expectedVersion) return;
      persistLocal(active);
    }, cfg.localDebounceMs);
  }

  async function persistLocal(session) {
    if (!storage || !session?.ownerDid) return true;
    try {
      await storage.putDraft(session.ownerDid, {
        ...session.draft,
        base_revision: session.baseRevision,
        etag: session.etag,
        local_version: session.localVersion,
        state: session.state,
        dirty: session.dirty,
        local_updated_at: new Date(now()).toISOString(),
      });
      if (active === session) {
        session.localPersisted = true;
        emit();
      }
      return true;
    } catch {
      // Never fall back to plaintext localStorage; keep in-memory and warn user.
      if (active === session) {
        session.localPersisted = false;
        emit();
      }
      return false;
    }
  }

  function scheduleServerSave() {
    if (!draftsClient || !active || !active.ownerDid || active.readOnlyLock) return;
    if (active.state === DRAFT_STATES.conflict || active.state === DRAFT_STATES.locked || active.state === DRAFT_STATES.undecryptable) {
      return;
    }
    if (serverTimer) clearTimer(serverTimer);
    serverTimer = setTimer(() => {
      serverTimer = null;
      if (serverMaxWaitTimer) { clearTimer(serverMaxWaitTimer); serverMaxWaitTimer = null; }
      syncNow();
    }, cfg.serverDebounceMs);

    if (!serverMaxWaitTimer) {
      serverMaxWaitTimer = setTimer(() => {
        serverMaxWaitTimer = null;
        if (serverTimer) { clearTimer(serverTimer); serverTimer = null; }
        syncNow();
      }, cfg.serverMaxWaitMs);
    }
  }

  /**
   * Executes a single in-flight PUT with a frozen snapshot.
   */
  /**
   * Loads the account sync preference. Default is ON. A local explicit opt-out
   * wins. If the preference cannot be read, fail closed for uploads but keep
   * the encrypted local copy.
   */
  async function refreshSyncPreference({ localOptOut = false } = {}) {
    if (localOptOut) {
      syncAllowed = false;
      syncPreferenceKnown = true;
      return { enabled: false };
    }
    if (!draftsClient?.getDraftSyncPreference) {
      syncAllowed = syncEnabled !== false;
      return { enabled: syncAllowed };
    }
    try {
      const pref = draftsClient.ensureDefaultDraftSync
        ? await draftsClient.ensureDefaultDraftSync({ ownerDid: currentOwnerDid })
        : await draftsClient.getDraftSyncPreference();
      syncAllowed = pref?.enabled === true && pref?.unset !== true && syncEnabled !== false;
      syncPreferenceKnown = true;
    } catch {
      syncAllowed = false;
      syncPreferenceKnown = false;
    }
    return { enabled: syncAllowed, known: syncPreferenceKnown };
  }

  function setSyncEnabled(enabled) {
    syncAllowed = Boolean(enabled);
    syncPreferenceKnown = true;
    if (syncAllowed && active?.dirty) scheduleServerSave();
    emit();
    return syncAllowed;
  }

  function markLegacyForMigration(session, serverDraft) {
    if (!session || !serverDraft?.legacyCiphertext) return;
    session.legacyCiphertext = true;
    if (session.state === DRAFT_STATES.conflict || session.readOnlyLock) return;
    scheduleServerSave();
  }

  async function draftKeyAvailable(ownerDid) {
    if (!keyProvider || typeof keyProvider.getKey !== 'function') return true;
    try {
      const rec = await keyProvider.getKey(ownerDid);
      if (!rec?.key) return rec?.reason === 'key_generation_mismatch' ? 'undecryptable' : false;
      return true;
    } catch {
      return false;
    }
  }

  async function syncNow({ keepalive = false, isRetry = false } = {}) {
    if (!active || !draftsClient || !active.ownerDid) return null;
    if (active.readOnlyLock) return null;
    if (!syncAllowed) {
      // Sync off (or preference unknown): keep encrypted local copy, never upload.
      await persistLocal(active);
      return null;
    }
    {
      const keyState = await draftKeyAvailable(active.ownerDid);
      if (keyState !== true) {
        active.state = keyState === 'undecryptable' ? DRAFT_STATES.undecryptable : DRAFT_STATES.locked;
        await persistLocal(active);
        emit();
        return null;
      }
    }
    if (composing && !keepalive) return null;
    if (inFlightPut) return inFlightPut;

    // Blank new draft must not create a server draft (§2.2).
    if (active.baseRevision === 0 && isDraftBlank(active.draft)) {
      active.dirty = false;
      emit();
      return null;
    }

    // Client-side content equality skip (server stores E2EE ciphertext only).
    if (!active.legacyCiphertext && active.lastSyncedContent && draftContentEqual(active.draft, active.lastSyncedContent)) {
      active.dirty = false;
      active.state = DRAFT_STATES.saved;
      emit();
      return null;
    }

    // Size guard before upload (256 KiB / 50,000 code points).
    const size = measureDraftSize(active.draft);
    active.size = size;
    if (!size.valid) {
      active.state = DRAFT_STATES.saveFailed;
      active.errorUi = mapDraftErrorToUi({
        status: size.exceedsBytes ? 413 : 422,
        code: size.exceedsBytes ? 'draft_too_large' : 'invalid_draft',
      });
      await persistLocal(active);
      emit();
      return null;
    }

    const session = active;
    const ownerAtSend = session.ownerDid;
    const draftIdAtSend = session.draft.id;
    const versionAtSend = session.localVersion;
    const frozenDraft = structuredClone(session.draft);
    frozenDraft.client_updated_at = new Date(now()).toISOString();

    const baseRevAtSend = session.baseRevision;
    const etagAtSend = session.etag;
    const reuseWireBody = isRetry ? session.frozenRetryWireBody : null;

    if (keepalive) {
      // Pre-build wire body to check ~64 KiB keepalive cap.
      const wireBody = reuseWireBody ?? await draftsClient.toWireDraftPayload({
        ownerDid: ownerAtSend,
        draft: frozenDraft,
        baseRevision: baseRevAtSend,
        deviceId,
      }).catch(() => null);
      if (!wireBody) return null;
      const wireBytes = new TextEncoder().encode(JSON.stringify(wireBody)).byteLength;
      if (wireBytes > DRAFT_LIMITS.maxKeepaliveBytes) {
        // Too large for keepalive — rely on encrypted IndexedDB dirty copy.
        await persistLocal(session);
        return null;
      }
      session.frozenRetryWireBody = wireBody;
    }

    session.state = DRAFT_STATES.saving;
    emit();

    const promise = (async () => {
      try {
        const result = await draftsClient.putDraft({
          ownerDid: ownerAtSend,
          draft: frozenDraft,
          baseRevision: baseRevAtSend,
          etag: etagAtSend,
          deviceId,
          keepalive,
          preBuiltWireBody: session.frozenRetryWireBody,
        });

        // Async response guard (§6.1): discard if account changed!
        if (currentOwnerDid !== ownerAtSend) return null;
        if (!active || active !== session || active.draft.id !== draftIdAtSend) return null;

        const newRev = result.draft?.revision ?? (baseRevAtSend + 1);
        session.baseRevision = newRev;
        session.etag = result.etag ?? formatStrongEtag(newRev);
        session.draft.expires_at = result.draft?.expires_at ?? session.draft.expires_at;
        session.draft.updated_at = result.draft?.updated_at ?? session.draft.updated_at;
        session.lastSyncedContent = structuredClone(frozenDraft);
        session.legacyCiphertext = false;
        session.frozenRetryWireBody = null;
        session.retryAttempt = 0;
        session.errorUi = null;

        if (session.localVersion === versionAtSend) {
          session.dirty = false;
          session.state = DRAFT_STATES.saved;
          await persistLocal(session);
          broadcast('saved', { ownerDid: ownerAtSend, draftId: draftIdAtSend, revision: newRev });
          emit();
        } else {
          // Newer local edits arrived while PUT was in-flight: keep newer UI & content,
          // update baseRevision only, and immediately schedule next PUT!
          session.dirty = true;
          session.state = DRAFT_STATES.editing;
          await persistLocal(session);
          emit();
          if (!composing) scheduleServerSave();
        }
        return result;
      } catch (error) {
        if (currentOwnerDid !== ownerAtSend) return null;
        if (!active || active !== session || active.draft.id !== draftIdAtSend) return null;

        const ui = mapDraftErrorToUi(error, { operation: 'save' });
        session.errorUi = ui;
        session.state = ui.state;

        if (ui.hideContent) {
          handleAccountSwitch(null);
          return null;
        }
        if (ui.state === DRAFT_STATES.conflict) {
          cancelTimers();
          session.conflict = {
            localDraft: structuredClone(session.draft),
            serverDraft: ui.serverDraft ? structuredClone(ui.serverDraft) : null,
            serverEtag: ui.serverDraft ? formatStrongEtag(ui.serverDraft.revision) : null,
          };
        } else if (ui.retryable && !keepalive) {
          session.retryAttempt += 1;
          const delay = ui.retryAfterMs ?? computeBackoffMs(session.retryAttempt, cfg, random);
          retryTimer = setTimer(() => {
            retryTimer = null;
            syncNow({ isRetry: true });
          }, delay);
        }

        await persistLocal(session);
        emit();
        return null;
      } finally {
        if (inFlightPut === promise) inFlightPut = null;
      }
    })();

    inFlightPut = promise;
    return promise;
  }

  /**
   * Flushes local + server draft state on visibilitychange hidden, route leave,
   * or pagehide via fetch keepalive (never sendBeacon). Never auto-publishes.
   */
  async function flush({ keepalive = true } = {}) {
    cancelTimers();
    if (!active || !active.dirty) return;
    await persistLocal(active);
    if (draftsClient && active.ownerDid && !active.readOnlyLock) {
      await syncNow({ keepalive });
    }
  }

  /**
   * Resolves a 409 draft_revision_conflict / 412 / 428.
   * Modes: 'keep_both' (default), 'use_server', 'keep_mine'.
   */
  async function resolveConflict(mode = 'keep_both') {
    if (!active || !active.conflict) return getSnapshot();
    const { localDraft, serverDraft, serverEtag } = active.conflict;

    if (mode === 'use_server') {
      if (!serverDraft) return getSnapshot();
      active.draft = {
        ...active.draft,
        title: serverDraft.title,
        body: serverDraft.body,
        metadata: structuredClone(serverDraft.metadata ?? {}),
        expires_at: serverDraft.expires_at,
        updated_at: serverDraft.updated_at,
      };
      active.baseRevision = serverDraft.revision;
      active.etag = serverEtag ?? formatStrongEtag(serverDraft.revision);
      active.dirty = false;
      active.conflict = null;
      active.errorUi = null;
      active.state = DRAFT_STATES.saved;
      active.lastSyncedContent = structuredClone(active.draft);
      await persistLocal(active);
      emit();
      return getSnapshot();
    }

    if (mode === 'keep_mine') {
      const targetRev = serverDraft?.revision ?? active.baseRevision;
      active.baseRevision = targetRev;
      active.etag = serverEtag ?? formatStrongEtag(targetRev);
      active.conflict = null;
      active.errorUi = null;
      active.dirty = true;
      active.state = DRAFT_STATES.editing;
      emit();
      await syncNow();
      return getSnapshot();
    }

    // Default: 'keep_both' — preserve server draft as-is, save local copy under a new UUID.
    const oldId = active.draft.id;
    const newId = newUuid();
    const copyDraft = {
      ...structuredClone(localDraft),
      id: newId,
    };
    try {
      const result = await draftsClient.putDraft({
        ownerDid: active.ownerDid,
        draft: copyDraft,
        baseRevision: 0,
        deviceId,
      });
      if (storage) {
        await storage.deleteDraft(active.ownerDid, oldId).catch(() => {});
      }
      await acquireEditLock(active.ownerDid, newId);
      active.draft = {
        ...copyDraft,
        expires_at: result.draft?.expires_at ?? null,
        updated_at: result.draft?.updated_at ?? null,
      };
      active.baseRevision = result.draft?.revision ?? 1;
      active.etag = result.etag ?? formatStrongEtag(active.baseRevision);
      active.dirty = false;
      active.conflict = null;
      active.errorUi = null;
      active.state = DRAFT_STATES.saved;
      active.lastSyncedContent = structuredClone(active.draft);
      await persistLocal(active);
      broadcast('saved', { ownerDid: active.ownerDid, draftId: newId, revision: active.baseRevision });
      emit();
      return getSnapshot();
    } catch (error) {
      // Save-as-new failed: retain local copy & allow retry.
      active.errorUi = mapDraftErrorToUi(error, { operation: 'save' });
      await persistLocal(active);
      emit();
      return getSnapshot();
    }
  }

  /**
   * Multi-tab lock helpers: save a copy under a new UUID or take over the lock.
   */
  async function saveAsCopy() {
    if (!active) return null;
    const newId = newUuid();
    await acquireEditLock(active.ownerDid, newId);
    active.draft.id = newId;
    active.baseRevision = 0;
    active.etag = null;
    active.readOnlyLock = false;
    active.dirty = true;
    active.state = DRAFT_STATES.editing;
    await persistLocal(active);
    emit();
    return getSnapshot();
  }

  async function takeOverEditLock() {
    if (!active || !active.ownerDid) return null;
    await acquireEditLock(active.ownerDid, active.draft.id, { steal: true });
    active.readOnlyLock = false;
    emit();
    return getSnapshot();
  }

  /**
   * Discards the current draft (cancels autosave, awaits in-flight PUT, sends DELETE,
   * or queues offline pending_operation if unreachable).
   */
  async function discardDraft() {
    if (!active) return { deleted: true };
    cancelTimers();
    if (inFlightPut) {
      await inFlightPut.catch(() => {});
    }
    const session = active;
    const did = session.ownerDid;
    const draftId = session.draft.id;
    session.state = DRAFT_STATES.discarding;
    emit();

    if (session.baseRevision >= 1 && draftsClient && did) {
      try {
        await draftsClient.deleteDraft({
          ownerDid: did,
          draftId,
          revision: session.baseRevision,
          etag: session.etag,
        });
      } catch (error) {
        const ui = mapDraftErrorToUi(error, { operation: 'delete' });
        if (ui.state === DRAFT_STATES.offline || ui.retryable) {
          // Queue offline delete in encrypted pending_operations
          if (storage) {
            await storage.putPendingOperation(did, {
              op_id: `delete:${draftId}`,
              type: 'delete_draft',
              draft_id: draftId,
              payload: {
                draft_id: draftId,
                revision: session.baseRevision,
                etag: session.etag,
              },
            }).catch(() => {});
          }
        } else if (ui.state !== DRAFT_STATES.discarded) {
          session.errorUi = ui;
          session.state = ui.state;
          emit();
          return { deleted: false, errorUi: ui };
        }
      }
    }

    if (storage && did) {
      await storage.deleteDraft(did, draftId).catch(() => {});
    }
    releaseEditLock();
    session.dirty = false;
    session.state = DRAFT_STATES.discarded;
    broadcast('deleted', { ownerDid: did, draftId });
    emit();
    active = null;
    return { deleted: true };
  }

  /**
   * Replays pending offline deletes & syncs dirty drafts on reconnect.
   * NEVER auto-republishes pending publishes!
   */
  async function handleReconnect() {
    const did = currentOwnerDid;
    if (!did || !draftsClient || !storage) return;

    const ops = await storage.listPendingOperations(did).catch(() => []);
    for (const op of ops) {
      if (op.type !== 'delete_draft') continue; // Never auto-publish on reconnect!
      try {
        await draftsClient.deleteDraft({
          ownerDid: did,
          draftId: op.payload.draft_id,
          revision: op.payload.revision,
          etag: op.payload.etag,
        });
        await storage.deletePendingOperation(did, op.op_id);
      } catch {
        // Leave in queue for next reconnect.
      }
    }

    if (active && active.ownerDid === did && active.dirty && active.state === DRAFT_STATES.offline) {
      await syncNow({ isRetry: true });
    }
  }

  /**
   * Publishes content via POST /api/v3/content with a persistent Idempotency-Key.
   * Locks button & editing, awaits in-flight PUT, syncs dirty draft first,
   * retries ambiguous failures up to 3 times with backoff + jitter, and never
   * auto-resends past 72h.
   */
  async function publish({
    entityType,
    entityId = null,
    payload,
    isManualRetry = false,
  }) {
    const did = currentOwnerDid;
    if (!did) throw new Error('unauthenticated');
    if (active?.state === DRAFT_STATES.publishing) return null;

    cancelTimers();
    if (inFlightPut) {
      await inFlightPut.catch(() => {});
    }

    // If locked without plaintext locally, cannot publish server-only draft
    if (active && active.state === DRAFT_STATES.locked && isDraftBlank(active.draft)) {
      throw new Error('draft_key_locked');
    }

    // Sync dirty draft first so server has latest revision (§2.6.5)
    let draftId = active?.draft?.id ?? null;
    let draftRevision = active?.baseRevision >= 1 ? active.baseRevision : null;
    if (active && active.dirty && draftsClient && !isManualRetry) {
      await syncNow();
      draftRevision = active.baseRevision >= 1 ? active.baseRevision : null;
    }
    // If draft was never synced to server, omit both draft_id & draft_revision (§2.6.4)
    if (!draftRevision) {
      draftId = null;
      draftRevision = null;
    }

    // Reuse persisted Idempotency-Key & payload snapshot on retry, or create on first press
    let pubState = active?.publishState ?? null;
    const nowMs = now();

    if (pubState && pubState.idempotencyKey) {
      const ageMs = nowMs - pubState.createdAtMs;
      if (ageMs >= DRAFT_LIMITS.idempotencyTtlMs) {
        // Past 72h: refuse auto/blind resend — ask user to check their published posts list
        const expiredUi = {
          code: 'idempotency_window_expired',
          status: 0,
          state: DRAFT_STATES.publishUnknown,
          retryable: false,
          stopSync: true,
          keepLocal: true,
          action: 'check_published_posts',
          messageKey: 'draft.error.publishWindowExpired',
        };
        if (active) {
          active.state = DRAFT_STATES.publishUnknown;
          active.errorUi = expiredUi;
          emit();
        }
        return { ok: false, state: DRAFT_STATES.publishUnknown, errorUi: expiredUi };
      }
    } else {
      const idempotencyKey = newUuid();
      const opId = `publish:${idempotencyKey}`;
      pubState = {
        opId,
        idempotencyKey,
        createdAtMs: nowMs,
        entityType,
        entityId,
        payload: structuredClone(payload),
        draftId,
        draftRevision,
        canRotateKey: false,
      };
      if (active) active.publishState = pubState;
      // Persist BEFORE sending (never inside server draft metadata!)
      if (storage) {
        await storage.putPendingOperation(did, {
          op_id: opId,
          type: 'publish_content',
          draft_id: draftId,
          created_at: new Date(nowMs).toISOString(),
          payload: pubState,
        }).catch(() => {});
      }
    }

    if (active) {
      active.state = DRAFT_STATES.publishing;
      active.errorUi = null;
      emit();
    }

    let attempt = 0;
    while (true) {
      try {
        const res = await publishFn({
          relayBaseUrl,
          fetchImpl,
          entityType: pubState.entityType,
          entityId: pubState.entityId ?? undefined,
          action: 'insert',
          payload: pubState.payload,
          expectedAuthorDid: did,
          idempotencyKey: pubState.idempotencyKey,
          ...(pubState.draftId && pubState.draftRevision
            ? { draftId: pubState.draftId, draftRevision: pubState.draftRevision }
            : {}),
          protocolVersion: DRAFT_LIMITS.defaultProtocolVersion,
          withMeta: true,
        });

        const receipt = res?.body ?? res;
        const replayed = String(res?.headers?.idempotencyReplayed ?? '').toLowerCase() === 'true';
        const draftConflictKept = receipt?.draft_deleted === false && receipt?.draft_conflict === true;

        // Cleanup pending publish op & local draft copy
        if (storage) {
          await storage.deletePendingOperation(did, pubState.opId).catch(() => {});
          if (active?.draft?.id && !draftConflictKept) {
            await storage.deleteDraft(did, active.draft.id).catch(() => {});
          }
        }

        if (active) {
          const publishedDraftId = active.draft.id;
          active.dirty = false;
          active.publishState = null;
          active.errorUi = null;
          active.state = DRAFT_STATES.published;
          releaseEditLock();
          broadcast('published', { ownerDid: did, draftId: publishedDraftId });
          emit();
        }

        return {
          ok: true,
          receipt,
          idempotencyKey: pubState.idempotencyKey,
          idempotencyReplayed: replayed,
          draftDeleted: receipt?.draft_deleted !== false,
          draftConflictKept,
        };
      } catch (error) {
        const ui = mapDraftErrorToUi(error, { operation: 'publish' });

        if (ui.state === DRAFT_STATES.publishUnknown && ui.retryable) {
          if (active) {
            active.state = DRAFT_STATES.publishUnknown;
            active.errorUi = ui;
            emit();
          }
          if (attempt < cfg.publishMaxAutoRetries) {
            attempt += 1;
            const delay = ui.retryAfterMs ?? computeBackoffMs(attempt, cfg, random);
            await sleep(delay, setTimer);
            continue;
          }
          // Exhausted auto-retries: stay locked in publishUnknown for manual retry
          return {
            ok: false,
            state: DRAFT_STATES.publishUnknown,
            idempotencyKey: pubState.idempotencyKey,
            errorUi: ui,
          };
        }

        // Deterministic 4xx: unlock editing, keep draft, allow key rotation only after content edit
        pubState.canRotateKey = true;
        if (active) {
          active.state = DRAFT_STATES.publishFailed;
          active.errorUi = ui;
          emit();
        }
        return {
          ok: false,
          state: DRAFT_STATES.publishFailed,
          idempotencyKey: pubState.idempotencyKey,
          errorUi: ui,
        };
      }
    }
  }

  /**
   * Logout step 1 (§4.6): flush unsynced drafts up to 3 seconds.
   * Clears synced local copies. If unsynced data or publishUnknown remains,
   * returns { needsChoice: true, choices: ['cancel', 'keep_encrypted', 'discard'] }.
   */
  async function prepareLogout(did = currentOwnerDid, { timeoutMs = cfg.logoutFlushTimeoutMs } = {}) {
    if (!did) return { needsChoice: false, unsyncedCount: 0, hasPublishUnknown: false };

    if (active && active.ownerDid === did && active.dirty) {
      await Promise.race([
        flush({ keepalive: false }).catch(() => {}),
        sleep(timeoutMs, setTimer),
      ]);
    }

    let unsyncedDrafts = [];
    let pendingOps = [];
    if (storage) {
      await storage.clearSyncedDrafts(did).catch(() => {});
      const allDrafts = await storage.listDrafts(did).catch(() => []);
      unsyncedDrafts = allDrafts.filter((d) => d.dirty || d.state !== DRAFT_STATES.saved);
      pendingOps = await storage.listPendingOperations(did).catch(() => []);
    }
    if (active && active.ownerDid === did && active.dirty) {
      if (!unsyncedDrafts.some((d) => d.id === active.draft.id)) {
        unsyncedDrafts.push(active.draft);
      }
    }

    const hasPublishUnknown =
      active?.state === DRAFT_STATES.publishUnknown ||
      pendingOps.some((op) => op.type === 'publish_content');

    const unsyncedCount = unsyncedDrafts.length + pendingOps.length;
    if (unsyncedCount === 0 && !hasPublishUnknown) {
      return { needsChoice: false, unsyncedCount: 0, hasPublishUnknown: false };
    }

    return {
      needsChoice: true,
      unsyncedCount,
      hasPublishUnknown,
      choices: ['cancel', 'keep_encrypted', 'discard'],
    };
  }

  /**
   * Logout step 2: apply user choice ('cancel' | 'keep_encrypted' | 'discard').
   * Per v0.3: 'keep_encrypted' keeps both encrypted copies AND DK so the same
   * account can decrypt on re-login; shared-computer mode deletes DK.
   */
  async function completeLogout(did = currentOwnerDid, choice = 'keep_encrypted', { sharedComputer = false } = {}) {
    if (choice === 'cancel') {
      return { proceed: false };
    }
    cancelTimers();
    releaseEditLock();

    if (choice === 'discard') {
      if (storage && did) {
        await storage.clearAccountData(did, { deleteKey: Boolean(sharedComputer) }).catch(() => {});
      }
      if (sharedComputer && keyProvider?.deleteLocalKey && did) {
        await keyProvider.deleteLocalKey(did).catch(() => {});
      }
    } else if (choice === 'keep_encrypted') {
      // Persist any in-memory dirty draft first; keep DK unless sharedComputer is explicitly set
      if (active && active.ownerDid === did && active.dirty) {
        await persistLocal(active);
      }
      if (sharedComputer && keyProvider?.deleteLocalKey && did) {
        await keyProvider.deleteLocalKey(did).catch(() => {});
      }
    }

    active = null;
    currentOwnerDid = null;
    broadcast('logout', { ownerDid: did });
    emit();
    return { proceed: true, choice };
  }

  /**
   * Immediately hides previous account's draft and stops its sync (§6.2.9).
   * Also used on bfcache pageshow (event.persisted) account check.
   */
  function handleAccountSwitch(nextOwnerDid) {
    if (nextOwnerDid === currentOwnerDid) return false;
    const prevDid = currentOwnerDid;
    cancelTimers();
    releaseEditLock();
    active = null;
    currentOwnerDid = nextOwnerDid ?? null;
    if (prevDid) {
      broadcast('account_changed', { ownerDid: prevDid });
    }
    emit();
    return true;
  }

  function destroy() {
    cancelTimers();
    releaseEditLock();
    if (channel) {
      try { channel.close(); } catch {}
      channel = null;
    }
  }

  return {
    openDraft,
    restoreDraft,
    updateDraft,
    setComposing,
    syncNow,
    flush,
    resolveConflict,
    saveAsCopy,
    takeOverEditLock,
    discardDraft,
    handleReconnect,
    publish,
    prepareLogout,
    completeLogout,
    handleAccountSwitch,
    getSnapshot,
    refreshSyncPreference,
    setSyncEnabled,
    destroy,
  };
}

function matchesFilter(draft, filter) {
  if (!filter) return true;
  if (filter.kind && draft.kind !== filter.kind) return false;
  if (filter.postType && draft.post_type !== filter.postType) return false;
  if (filter.boardId && draft.board_id !== filter.boardId) return false;
  if (filter.threadId && draft.thread_id !== filter.threadId) return false;
  if (filter.parentPostId && draft.parent_post_id !== filter.parentPostId) return false;
  return true;
}

function isExpiringSoon(expiresAt, nowMs) {
  if (!expiresAt) return false;
  const ts = Date.parse(expiresAt);
  if (!Number.isFinite(ts)) return false;
  const remainingMs = ts - nowMs;
  return remainingMs > 0 && remainingMs <= DRAFT_LIMITS.expiryWarnDays * 24 * 60 * 60 * 1000;
}

function computeBackoffMs(attempt, cfg, random) {
  const exp = Math.min(cfg.maxRetryDelayMs, cfg.baseRetryDelayMs * (2 ** Math.max(0, attempt - 1)));
  const jitter = Math.round(exp * 0.25 * random());
  return exp + jitter;
}

function sleep(ms, setTimer) {
  return new Promise((resolve) => setTimer(resolve, Math.max(0, ms)));
}
