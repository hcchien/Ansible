// V3 composer draft sync runtime — lazy-loaded (external dynamic import) so the
// main bundle stays within the Brotli budget.
//
// HC decision: end-to-end encrypted draft sync is ON BY DEFAULT for signed-in
// accounts. Users can turn it off; turning off deletes the server ciphertext
// after confirmation and keeps the encrypted local copy.
//
// Invariants:
// - Uploads only ever carry the AES-GCM envelope produced by the drafts client.
// - No draft key on this device (or key generation mismatch) => `locked`:
//   local encrypted copy only, never upload.
// - Server preference unavailable (endpoint missing / error) => keep local,
//   do not upload (fail closed), show that sync status is unknown.

import { createIndexedDbDraftStorage } from './v3_draft_storage.mjs';
import { createStubDraftKeyProvider, createAesGcmDraftCipher, DraftCryptoError } from './v3_draft_crypto.mjs';
import { createV3DraftsClient, DRAFT_STATES } from './v3_drafts_client.mjs';
import { draftText } from './v3_draft_copy.mjs';
import { showDraftDialog } from './v3_draft_dialog.mjs';

export const DRAFT_SYNC_LOCAL_PREFIX = 'elix:draft-sync-off:';
const SERVER_ID_PREFIX = 'elix:draft-sync-id:';
const SERVER_REV_PREFIX = 'elix:draft-sync-rev:';

function legacyDraftSyncCopy(locale = 'zh-TW') {
  const zh = String(locale).startsWith('zh');
  return zh ? {
    synced: '已端對端加密同步到你的帳號',
    localOnly: '草稿已加密儲存在此裝置',
    locked: '草稿已鎖定：這台裝置還沒有草稿金鑰，內容只保存在本機加密副本。',
    unlock: '解鎖草稿',
    setup: '設定草稿金鑰',
    lockedUnavailable: '草稿金鑰的跨裝置解鎖尚未開放；草稿仍保存在本機加密副本，不會以明文上傳。',
    undecryptable: '無法用這台裝置的金鑰解密同步的草稿；本機加密副本已保留。',
    off: '草稿同步已關閉，草稿只加密儲存在此裝置',
    unavailable: '暫時無法確認同步設定，草稿先加密儲存在此裝置',
    failed: '同步失敗，草稿已加密儲存在此裝置，稍後會再試',
    conflict: '這份草稿在其他裝置有較新版本；這台裝置的內容已保留在本機',
    settingTitle: '同步加密草稿',
    settingBody: '預設開啟。草稿內容會先在這台裝置加密再同步，你可以隨時關閉。',
    turnOff: '關閉同步',
    turnOn: '開啟同步',
    offDone: '已關閉同步。',
    onDone: '已開啟同步。',
    changeFailed: '無法更新同步設定，請稍後再試。',
    statusOn: '目前：同步開啟（預設）',
    statusOff: '目前：同步關閉',
    statusUnknown: '目前：無法確認同步設定',
  } : {
    synced: 'Synced end-to-end encrypted to your account',
    localOnly: 'Draft saved encrypted on this device',
    locked: 'Drafts locked: this device has no draft key yet, so the draft is kept only in the encrypted local copy.',
    unlock: 'Unlock drafts',
    setup: 'Set up draft key',
    lockedUnavailable: 'Cross-device draft key unlock is not available yet. The draft stays in the encrypted local copy and is never uploaded in plaintext.',
    undecryptable: 'The synced draft cannot be decrypted with this device’s key. The encrypted local copy is kept.',
    off: 'Draft sync is off; drafts are saved encrypted on this device only',
    unavailable: 'Sync setting unavailable right now; draft saved encrypted on this device',
    failed: 'Sync failed; draft saved encrypted on this device and will retry later',
    conflict: 'This draft has a newer version on another device; this device’s version is kept locally',
    settingTitle: 'Sync encrypted drafts',
    settingBody: 'On by default. Draft content is encrypted on this device before syncing. You can turn it off at any time.',
    turnOff: 'Turn off sync',
    turnOn: 'Turn on sync',
    offDone: 'Sync turned off.',
    onDone: 'Sync turned on.',
    changeFailed: 'Could not update the sync setting. Try again later.',
    statusOn: 'Currently: sync on (default)',
    statusOff: 'Currently: sync off',
    statusUnknown: 'Currently: sync setting unavailable',
  };
}

export function draftSyncCopy(locale = 'zh-TW') {
  const t = (key, params) => draftText(locale, key, params);
  return {
    ...legacyDraftSyncCopy(locale),
    locked: t('drafts.status.locked'),
    unlock: t('drafts.unlock.submit'),
    setup: t('drafts.disable.unlockFirst'),
    undecryptable: t('drafts.status.undecryptable'),
    off: t('drafts.status.localOnly'),
    unavailable: t('drafts.sync.unavailable'),
    failed: t('drafts.status.syncFailed'),
    settingTitle: t('drafts.settings.title'),
    settingBody: t('drafts.settings.subtitle'),
    offDone: t('drafts.disable.done'),
    onDone: t('drafts.enable.done'),
    changeFailed: t('drafts.settings.changeFailed'),
    statusOn: t('drafts.settings.statusOn'),
    statusOff: t('drafts.settings.statusOff'),
    statusUnknown: t('drafts.settings.statusUnknown'),
  };
}

function safeStorage(s) {
  try { return s ?? globalThis.localStorage ?? null; } catch { return null; }
}

export function readLocalSyncOff(storage, ownerDid) {
  try { return safeStorage(storage)?.getItem(DRAFT_SYNC_LOCAL_PREFIX + ownerDid) === '1'; } catch { return false; }
}
export function writeLocalSyncOff(storage, ownerDid, off) {
  try {
    const s = safeStorage(storage);
    if (!s) return;
    if (off) s.setItem(DRAFT_SYNC_LOCAL_PREFIX + ownerDid, '1');
    else s.removeItem(DRAFT_SYNC_LOCAL_PREFIX + ownerDid);
  } catch {}
}

function composerKind(target) {
  return target?.[0] === 'reply' ? 'reply' : 'post';
}

export function createDraftSyncRuntime({
  relayBaseUrl = '',
  fetchImpl = globalThis.fetch,
  storage = null,
  draftStorage = null,
  keyProvider = null,
  draftsClient = null,
  localStorageLike = null,
  cryptoImpl = globalThis.crypto,
  locale = () => 'zh-TW',
  dialogImpl = null,
  documentLike = globalThis.document,
  recoverDrafts = null,
  flushLocal = null,
  exclusiveLocal = null,
  debounceMs = 1500,
  setTimer = globalThis.setTimeout.bind(globalThis),
  clearTimer = globalThis.clearTimeout.bind(globalThis),
} = {}) {
  const ds = draftStorage ?? storage ?? createIndexedDbDraftStorage();
  const keys = keyProvider ?? createStubDraftKeyProvider({ storage: ds, cryptoImpl });
  const cipher = createAesGcmDraftCipher({ keyProvider: keys, cryptoImpl });
  const client = draftsClient ?? createV3DraftsClient({ relayBaseUrl, fetchImpl, cipher });
  const ls = safeStorage(localStorageLike);
  const slots = new Map(); // slot -> { owner, target, id, status, timer, serverId, revision, dirty }
  const prefs = new Map(); // owner -> { enabled, known }
  const listeners = new Set();
  const disabling = new Set();
  const changing = new Set();
  const preferenceEpoch = new Map();
  function bumpPreference(owner) {
    preferenceEpoch.set(owner, (preferenceEpoch.get(owner) ?? 0) + 1);
  }
  const activeSyncs = new Set();

  function notify(slot) { for (const fn of listeners) { try { fn(slot); } catch {} } }

  async function loadPreference(owner, { refresh = false } = {}) {
    if (!owner) return { enabled: false, known: true };
    if (disabling.has(owner) && prefs.has(owner)) return prefs.get(owner);
    if (!refresh && prefs.has(owner)) return prefs.get(owner);
    const epoch = preferenceEpoch.get(owner) ?? 0;
    let pref;
    try {
      // Never-configured accounts are enabled with only_if_unset (Flutter parity).
      const res = await client.ensureDefaultDraftSync({ ownerDid: owner });
      pref = { enabled: res.enabled === true && !res.unset, known: true, unset: res.unset };
    } catch {
      // 404 (endpoint not deployed) or other errors: keep local, pause sync.
      pref = { enabled: false, known: false };
    }
    if (epoch !== (preferenceEpoch.get(owner) ?? 0) && prefs.has(owner)) return prefs.get(owner);
    prefs.set(owner, pref);
    return pref;
  }

  async function keyState(owner, keyId = null) {
    try {
      const rec = await keys.getKey(owner, keyId);
      if (!rec?.key) return rec?.reason === 'key_generation_mismatch' ? 'undecryptable' : 'locked';
      return 'ok';
    } catch {
      return 'locked';
    }
  }

  function serverIdFor(owner, id) {
    try { return ls?.getItem(SERVER_ID_PREFIX + owner + ':' + id) ?? null; } catch { return null; }
  }
  function rememberServer(owner, id, serverId, revision) {
    try {
      ls?.setItem(SERVER_ID_PREFIX + owner + ':' + id, serverId);
      ls?.setItem(SERVER_REV_PREFIX + owner + ':' + id, String(revision ?? 0));
    } catch {}
  }
  function revisionFor(owner, id) {
    try { return Number(ls?.getItem(SERVER_REV_PREFIX + owner + ':' + id) ?? 0) || 0; } catch { return 0; }
  }

  function setStatus(entry, status) {
    entry.status = status;
    notify(entry.slot);
  }

  async function syncEntry(entry) {
    const { owner, id } = entry;
    const pref = await loadPreference(owner);
    if (!pref.known) return setStatus(entry, 'syncUnavailable');
    if (!pref.enabled) return setStatus(entry, 'syncOff');
    const ks = await keyState(owner);
    if (ks !== 'ok') return setStatus(entry, ks);
    const record = await ds.getDraft(owner, id).catch(() => null);
    if (!record) return;
    let serverId = entry.serverId ?? serverIdFor(owner, id);
    if (!serverId) {
      serverId = cryptoImpl.randomUUID().toLowerCase();
    }
    const baseRevision = entry.revision ?? revisionFor(owner, id);
    const kind = composerKind(entry.target);
    if (disabling.has(owner)) { entry.dirty = true; return; }
    try {
      const result = await client.putDraft({
        ownerDid: owner,
        draft: {
          id: serverId,
          kind,
          post_type: kind === 'reply' ? null : (entry.target?.[1] && entry.target[0] === 'post' ? entry.target[1] : 'thread'),
          board_id: entry.target?.[0] === 'post' ? (entry.target?.[2] ?? null) : (entry.target?.[1] ?? null),
          thread_id: kind === 'reply' ? (entry.target?.[2] ?? null) : null,
          parent_post_id: kind === 'reply' ? (entry.target?.[3] ?? null) : null,
          title: record.title ?? '',
          body: record.body ?? '',
          metadata: { ...(record.metadata ?? {}), composer_target: entry.target, composer_slot: id },
          client_updated_at: new Date().toISOString(),
        },
        baseRevision,
      });
      const rev = result?.draft?.revision ?? result?.revision ?? baseRevision + 1;
      entry.serverId = serverId;
      entry.revision = rev;
      rememberServer(owner, id, serverId, rev);
      entry.dirty = false;
      setStatus(entry, 'synced');
    } catch (error) {
      if (error instanceof DraftCryptoError && error.code === 'draft_key_locked') return setStatus(entry, 'locked');
      const code = error?.code ?? error?.body?.error;
      if (error?.status === 403 && code === 'draft_sync_not_enabled') {
        prefs.set(owner, { enabled: false, known: true });
        return setStatus(entry, 'syncOff');
      }
      if (error?.status === 409 || error?.status === 412) return setStatus(entry, 'syncConflict');
      setStatus(entry, 'syncFailed');
    }
  }

  function trackedSync(entry) {
    if (disabling.has(entry.owner)) {
      entry.dirty = true;
      return Promise.resolve();
    }
    const job = syncEntry(entry).catch(() => {});
    activeSyncs.add(job);
    job.finally(() => activeSyncs.delete(job));
    return job;
  }

  function schedule(entry) {
    if (entry.timer) clearTimer(entry.timer);
    entry.timer = setTimer(() => { entry.timer = null; trackedSync(entry); }, debounceMs);
  }

  async function restoreFromServer(entry, apply) {
    const pref = await loadPreference(entry.owner);
    if (!pref.known || !pref.enabled) return;
    try {
      const list = await client.listDrafts({ ownerDid: entry.owner, limit: 50 });
      for (const item of list.drafts ?? []) {
        if (item.decryptError) {
          const code = item.decryptError?.code;
          setStatus(entry, code === 'draft_key_locked' ? 'locked' : 'undecryptable');
          continue;
        }
        const full = await client.getDraft({ ownerDid: entry.owner, draftId: item.id });
        const d = full?.draft;
        if (!d || JSON.stringify(d.metadata?.composer_target ?? null) !== JSON.stringify(entry.target)) continue;
        entry.serverId = d.id;
        entry.revision = d.revision;
        if (d.legacyCiphertext) { entry.dirty = true; schedule(entry); }
        rememberServer(entry.owner, entry.id, d.id, d.revision);
        const local = await ds.getDraft(entry.owner, entry.id).catch(() => null);
        if (!local && (d.title || d.body)) {
          await ds.putDraft(entry.owner, { id: entry.id, kind: entry.target[0], title: d.title, body: d.body,
            metadata: { ...(d.metadata ?? {}) }, dirty: false, state: 'saved' });
          apply?.({ title: d.title, body: d.body, metadata: d.metadata ?? {} });
          setStatus(entry, 'synced');
        }
        return;
      }
    } catch (error) {
      if (error instanceof DraftCryptoError && error.code === 'draft_key_locked') setStatus(entry, 'locked');
    }
  }

  function matchesSavedDraft(d, entry) {
    const t = entry.target;
    if (!Array.isArray(t) || !d.metadata?.server_draft_id || d.metadata.adopted_by) return false;
    if (Array.isArray(d.metadata.composer_target)) {
      return JSON.stringify(d.metadata.composer_target) === JSON.stringify(t);
    }
    const r = d.metadata.saved_routing ?? d;
    if (t[0] === 'reply') {
      return r.kind === 'reply' && (r.thread_id ?? null) === (t[2] ?? null)
        && (r.parent_post_id ?? null) === (t[3] ?? null)
        && (!r.board_id || !t[1] || r.board_id === t[1]);
    }
    if (t[0] !== 'post' || r.kind === 'reply') return false;
    const norm = (v) => (!v || v === 'thread' ? 'discussion' : v);
    return norm(r.post_type) === norm(t[1]) && (r.board_id ?? '') === (t[2] ?? '');
  }

  // Works offline and with sync off: Flutter drafts are stored under their own ids.
  async function restoreSavedLocal(entry, apply) {
    try {
      return await localExclusive(async () => {
        if (entry.removed || disabling.has(entry.owner)) return false;
        if (await ds.getDraft(entry.owner, entry.id)) return false;
        const all = await ds.listDrafts(entry.owner);
        const d = all.find((item) => item.id !== entry.id && matchesSavedDraft(item, entry));
        if (!d) return false;
        const metadata = { ...(d.metadata ?? {}) };
        if (entry.target?.[0] === 'post' && entry.target[1] === 'poll' && !Array.isArray(metadata.options)) {
          metadata.options = ['', ''];
          metadata.duration ??= '3';
        }
        const record = { id: entry.id, kind: entry.target[0], title: d.title, body: d.body, metadata,
          dirty: true, state: 'editing' };
        await ds.putDraft(entry.owner, record);
        const { owner_did: _owner, ...original } = d;
        await ds.putDraft(entry.owner, { ...original, metadata: { ...d.metadata, adopted_by: entry.id } });
        apply?.(record);
        return true;
      });
    } catch {
      return false;
    }
  }

  const bridge = {
    onOpen(slot, owner, target, id, apply) {
      const entry = { slot, owner, target, id, status: '', timer: null };
      slots.set(slot, entry);
      const job = restoreSavedLocal(entry, apply).then(async (restored) => {
        if (!restored && !disabling.has(owner)) await restoreFromServer(entry, apply);
      }).catch(() => {});
      activeSyncs.add(job);
      job.finally(() => activeSyncs.delete(job));
      job.then(async () => {
        // Drafts typed before this runtime finished loading still sync.
        const local = await ds.getDraft(owner, id).catch(() => null);
        if (!entry.removed && local && (local.title || local.body) && local.dirty !== false) schedule(entry);
      });
    },
    onSaved(slot) {
      const entry = slots.get(slot);
      if (!entry) return;
      entry.dirty = true;
      schedule(entry);
    },
    onRemoved(slot) {
      const entry = slots.get(slot);
      if (!entry) return;
      entry.removed = true;
      if (entry.timer) { clearTimer(entry.timer); entry.timer = null; }
      Promise.resolve().then(() => localExclusive(async () => {
        for (const d of await ds.listDrafts(entry.owner)) {
          if (d.metadata?.adopted_by === entry.id) await ds.deleteDraft(entry.owner, d.id);
        }
      })).catch(() => {});
      const serverId = entry.serverId ?? serverIdFor(entry.owner, entry.id);
      if (!serverId) return;
      loadPreference(entry.owner).then((pref) => {
        if (!pref.enabled) return null;
        return client.deleteDraft({ ownerDid: entry.owner, draftId: serverId, revision: entry.revision ?? revisionFor(entry.owner, entry.id) });
      }).catch(() => {});
    },
    statusFor(slot) { return slots.get(slot)?.status ?? ''; },
    subscribe(fn) { listeners.add(fn); return () => listeners.delete(fn); },
    async flush() {
      const jobs = [];
      for (const entry of slots.values()) {
        if (entry.timer) { clearTimer(entry.timer); entry.timer = null; jobs.push(trackedSync(entry)); }
      }
      await Promise.all(jobs);
    },
  };

  async function unlock(owner) {
    // v0.3 key envelopes (Passkey PRF / Recovery Code) are still stubbed.
    try { await keys.unlockWithPasskeyPrf(owner); return { ok: true }; }
    catch (error) { return { ok: false, code: error?.code ?? 'unlock_failed' }; }
  }

  let activeDocument = documentLike;
  function dialog(spec) {
    return showDraftDialog({ ...spec, document: activeDocument });
  }

  async function askDisable(kind, n = 0) {
    const t = (key, params) => draftText(locale(), key, params);
    if (dialogImpl) return dialogImpl({ kind, count: n });
    if (kind === 'initial') {
      return dialog({
        kind: 'disable',
        title: t('drafts.disable.title'),
        body: t('drafts.disable.body'),
        actions: [
          { value: 'cancel', label: t('drafts.action.cancel') },
          { value: 'confirm', label: t('drafts.disable.confirm'), style: 'danger-action' },
        ],
      });
    }
    return dialog({
      kind: 'undecryptable',
      title: t('drafts.disable.title'),
      body: n ? t('drafts.disable.undecryptable', { n }) : t('drafts.disable.undecryptableNoCount'),
      actions: [
        { value: 'unlock', label: t('drafts.disable.unlockFirst'), style: 'primary-action' },
        { value: 'cancel', label: t('drafts.action.cancel') },
        { value: 'force', label: t('drafts.disable.forceConfirm'), style: 'danger-action' },
      ],
    });
  }

  async function unlockRecovery(owner) {
    // The Recovery Code flow is integrated here when available.
    if (!recoverDrafts) return { ok: false };
    try { return await recoverDrafts(owner); }
    catch { return { ok: false }; }
  }

  async function showUnlockUnavailable() {
    if (dialogImpl) return;
    const t = (key) => draftText(locale(), key);
    await dialog({
      kind: 'unlock-unavailable',
      title: t('drafts.disable.unlockFirst'),
      body: t('drafts.unlock.webUnavailable'),
      actions: [{ value: 'cancel', label: t('drafts.action.cancel') }],
    });
  }

  function sameContent(local, d) {
    if ((local.title ?? '') !== (d.title ?? '') || (local.body ?? '') !== (d.body ?? '')) return false;
    for (const key of ['options', 'duration', 'selections']) {
      const x = local.metadata?.[key];
      const y = d.metadata?.[key];
      if (x != null && y != null && JSON.stringify(x) !== JSON.stringify(y)) return false;
    }
    return true;
  }

  const localExclusive = (fn) => exclusiveLocal ? exclusiveLocal(fn) : fn();

  async function saveServerDraftsLocally(owner) {
    const all = await client.getAllDrafts({ ownerDid: owner });
    await flushLocal?.();
    return localExclusive(async () => {
      const undecryptable = [];
      const used = new Set();
      for (const d of all) {
        if (d.decryptError) {
          undecryptable.push(d.id + ':' + d.revision);
          continue;
        }
        const target = d.metadata?.composer_target;
        let mapped = typeof d.metadata?.composer_slot === 'string' && d.metadata.composer_slot
          ? d.metadata.composer_slot : null;
        if (!mapped) {
          for (const entry of slots.values()) {
            if (entry.owner === owner && (entry.serverId ?? serverIdFor(owner, entry.id)) === d.id) {
              mapped = entry.id;
              break;
            }
          }
        }
        let id = String(mapped ?? d.id).toLowerCase();
        let local = await ds.getDraft(owner, id);
        if (used.has(id) || (local && !sameContent(local, d))) {
          // Never overwrite a different local version. Keep the server version separately.
          let n = 0;
          do {
            id = ('conflict-' + d.id + (n ? '-' + n : '')).toLowerCase();
            n += 1;
            local = await ds.getDraft(owner, id);
          } while (used.has(id) || (local && !sameContent(local, d)));
        }
        used.add(id);
        const record = {
          id,
          kind: Array.isArray(target) && typeof target[0] === 'string' ? target[0] : d.kind,
          post_type: d.post_type ?? null,
          board_id: d.board_id ?? null,
          thread_id: d.thread_id ?? null,
          parent_post_id: d.parent_post_id ?? null,
          title: d.title ?? '',
          body: d.body ?? '',
          metadata: {
            ...(d.metadata ?? {}),
            ...(local?.metadata ?? {}),
            server_draft_id: d.id,
            ...(d.client_updated_at ? { client_updated_at: d.client_updated_at } : {}),
            ...(d.device_id ? { device_id: d.device_id } : {}),
            saved_routing: {
              kind: d.kind,
              post_type: d.post_type ?? null,
              board_id: d.board_id ?? null,
              thread_id: d.thread_id ?? null,
              parent_post_id: d.parent_post_id ?? null,
            },
          },
          // dirty keeps the copy after logout; the server copy is about to be deleted.
          base_revision: 0,
          etag: null,
          dirty: true,
          state: 'editing',
          expires_at: null,
        };
        await ds.putDraft(owner, record);
        const verified = await ds.getDraft(owner, id);
        if (!verified || !sameContent(verified, d)) throw new Error('local_draft_save_failed');
      }
      return { undecryptable, total: all.length };
    });
  }

  async function turnOff(owner) {
    if (disabling.has(owner) || changing.has(owner)) return { changed: false, busy: true };
    changing.add(owner);
    try { return await confirmAndTurnOff(owner); }
    finally { changing.delete(owner); }
  }

  async function confirmAndTurnOff(owner) {
    let first;
    try { first = await askDisable('initial'); }
    catch (error) { return { changed: false, error }; }
    if (first !== 'confirm') return { changed: false, cancelled: true };
    if (disabling.has(owner)) return { changed: false, busy: true };
    disabling.add(owner);
    let completed = false;
    try {
      for (const entry of slots.values()) {
        if (entry.owner === owner && entry.timer) {
          clearTimer(entry.timer);
          entry.timer = null;
          entry.dirty = true;
        }
      }
      await Promise.all([...activeSyncs]);

      let saved = await saveServerDraftsLocally(owner);
      const approved = new Set();
      while (saved.undecryptable.some((id) => !approved.has(id))) {
        const choice = await askDisable('undecryptable', saved.undecryptable.length);
        if (choice === 'unlock') {
          const unlocked = await unlockRecovery(owner);
          if (unlocked.ok) {
            saved = await saveServerDraftsLocally(owner);
            continue;
          }
          await showUnlockUnavailable();
          continue;
        }
        if (choice !== 'force') return { changed: false, cancelled: true };
        for (const id of saved.undecryptable) approved.add(id);
        // Another device may have added drafts while the user was deciding.
        saved = await saveServerDraftsLocally(owner);
      }

      // Any remaining local copies must survive logout after the server deletion.
      const savedLocalIds = await localExclusive(async () => {
        const locals = await ds.listDrafts(owner);
        for (const local of locals) {
          if (local.dirty === false || local.base_revision > 0) {
            const { owner_did: _owner, local_updated_at: _updated, ...rest } = local;
            await ds.putDraft(owner, { ...rest, dirty: true, state: 'editing', base_revision: 0, etag: null });
          }
        }
        return locals.map((local) => local.id);
      });

      const res = await client.setDraftSyncPreference({ ownerDid: owner, enabled: false, deleteEnvelopes: true });
      if (res.enabled || res.unset) return { changed: false, error: new Error('draft_consent_not_confirmed') };
      bumpPreference(owner);
      prefs.set(owner, { enabled: false, known: true });
      for (const id of savedLocalIds) {
        try {
          ls?.removeItem(SERVER_ID_PREFIX + owner + ':' + id);
          ls?.removeItem(SERVER_REV_PREFIX + owner + ':' + id);
        } catch {}
      }
      for (const entry of slots.values()) {
        if (entry.owner !== owner) continue;
        entry.serverId = undefined;
        entry.revision = 0;
        try {
          ls?.removeItem(SERVER_ID_PREFIX + owner + ':' + entry.id);
          ls?.removeItem(SERVER_REV_PREFIX + owner + ':' + entry.id);
        } catch {}
        entry.dirty = true;
        setStatus(entry, 'syncOff');
      }
      completed = true;
      return { changed: true, enabled: false };
    } catch (error) {
      return { changed: false, error };
    } finally {
      disabling.delete(owner);
      if (!completed) {
        for (const entry of slots.values()) {
          if (entry.owner === owner && entry.dirty) schedule(entry);
        }
      }
    }
  }

  async function turnOn(owner) {
    if (changing.has(owner)) return { changed: false, busy: true };
    changing.add(owner);
    try { return await enableSync(owner); }
    finally { changing.delete(owner); }
  }

  async function enableSync(owner) {
    try {
      const res = await client.setDraftSyncPreference({ ownerDid: owner, enabled: true });
      if (!res.enabled) return { changed: false, error: new Error('draft_consent_not_confirmed') };
    } catch (error) {
      return { changed: false, error };
    }
    bumpPreference(owner);
    prefs.set(owner, { enabled: true, known: true });
    for (const entry of slots.values()) if (entry.owner === owner && entry.dirty) schedule(entry);
    return { changed: true, enabled: true };
  }

  const messages = new WeakMap();
  let settingsContainer = null;
  let settingsOwner = null;
  async function mountSettings(container, owner) {
    if (!container || !owner) return;
    const same = settingsContainer === container && settingsOwner === owner;
    // Keep the disabled controls while an operation is in progress.
    if (changing.has(owner) && same) return;
    const copy = draftSyncCopy(locale());
    const pref = await loadPreference(owner, { refresh: true });
    const status = !pref.known ? copy.statusUnknown : pref.enabled ? copy.statusOn : copy.statusOff;
    const doc = container.ownerDocument;
    container.replaceChildren();
    const h = doc.createElement('h2'); h.textContent = copy.settingTitle;
    const p = doc.createElement('p'); p.textContent = copy.settingBody;
    const privacy = doc.createElement('details');
    const privacySummary = doc.createElement('summary');
    privacySummary.textContent = String(locale()).startsWith('zh') ? '伺服器看得到什麼？' : 'What can the server see?';
    const privacyText = doc.createElement('p');
    privacyText.textContent = draftText(locale(), 'drafts.privacy.metadata');
    privacy.append(privacySummary, privacyText);

    const s = doc.createElement('p'); s.setAttribute('role', 'status'); s.textContent = status;
    const b = doc.createElement('button');
    b.type = 'button';
    b.className = pref.enabled ? 'danger-action' : 'secondary-action';
    b.textContent = pref.enabled ? copy.turnOff : copy.turnOn;
    b.setAttribute('data-draft-sync-toggle', pref.enabled ? 'off' : 'on');
    const msg = doc.createElement('p'); msg.setAttribute('role', 'status');
    b.disabled = changing.has(owner);
    b.onclick = async () => {
      if (b.disabled || changing.has(owner)) return;
      b.disabled = true;
      container.setAttribute('aria-busy', 'true');
      activeDocument = doc;
      msg.textContent = draftText(locale(), 'drafts.settings.processing');
      let res;
      try {
        res = pref.enabled ? await turnOff(owner) : await turnOn(owner);
      } catch (error) {
        res = { changed: false, error };
      }
      container.removeAttribute?.('aria-busy');
      const target = settingsOwner === owner && settingsContainer ? settingsContainer : container;
      if (res.cancelled) {
        if (target !== container) {
          await mountSettings(target, owner);
        } else {
          msg.textContent = '';
          b.disabled = false;
        }
        return;
      }
      await mountSettings(target, owner);
      const output = messages.get(target) ?? msg;
      if (output) {
        output.textContent = res.changed
          ? (pref.enabled ? copy.offDone : copy.onDone)
          : copy.changeFailed;
      }
    };
    settingsContainer = container;
    settingsOwner = owner;
    messages.set(container, msg);
    container.append(h, p, s, b, msg, privacy);

    // Keep every locally saved draft, including Flutter drafts and conflict
    // copies, readable after server copies have been deleted.
    const zh = String(locale()).startsWith('zh');
    const details = doc.createElement('details');
    details.className = 'draft-local-list';
    details.setAttribute('data-local-drafts', '');
    const summary = doc.createElement('summary');
    summary.textContent = zh ? '這台裝置上的草稿' : 'Drafts on this device';
    const list = doc.createElement('div');
    details.append(summary, list);
    details.ontoggle = async () => {
      list.replaceChildren();
      if (!details.open) return;
      try {
        const drafts = await ds.listDrafts(owner);
        if (!details.open) return;
        list.replaceChildren();
        if (!drafts.length) {
          const empty = doc.createElement('p');
          empty.textContent = zh ? '這台裝置沒有保存的草稿。' : 'No drafts are saved on this device.';
          list.append(empty);
        }
        for (const d of drafts) {
          const item = doc.createElement('article');
          item.className = 'draft-dialog';
          const title = doc.createElement('h3');
          title.textContent = d.title || (d.kind === 'reply' ? (zh ? '回覆草稿' : 'Reply draft') : (zh ? '未命名草稿' : 'Untitled draft'));
          const body = doc.createElement('pre');
          body.className = 'draft-conflict-body';
          body.textContent = d.body;
          item.append(title, body);
          if (Array.isArray(d.metadata?.options) && d.metadata.options.length) {
            const options = doc.createElement('p');
            options.textContent = d.metadata.options.join(' / ');
            item.append(options);
          }
          list.append(item);
        }
      } catch {
        const error = doc.createElement('p');
        error.setAttribute('role', 'alert');
        error.textContent = zh ? '無法讀取這台裝置上的草稿，請再試一次。' : 'Couldn’t read drafts on this device. Try again.';
        list.replaceChildren(error);
      }
    };
    container.append(details);
  }

  return { bridge, loadPreference, turnOff, turnOn, unlock, mountSettings, keyState };
}
