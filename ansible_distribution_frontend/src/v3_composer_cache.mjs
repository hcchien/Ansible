import { createIndexedDbDraftStorage } from './v3_draft_storage.mjs';

// The home input, open editor and inline reply can coexist. Each gets its own
// slot. Serialize writes so a slow encryption cannot undo a discard or publish.
export function createComposerCache(storage = createIndexedDbDraftStorage(), onStatus = () => {}) {
  let tail = Promise.resolve();
  const pending = new Map();
  function enqueue(action) {
    const next = tail.then(action);
    tail = next.catch(() => {});
    return next;
  }

  // Optional server-sync bridge (lazy-loaded runtime). Local encrypted writes
  // never wait for it.
  let bridge = null;
  const openSlots = new Map(); // slot -> { owner, target, id, apply }
  function setBridge(next) {
    bridge = next ?? null;
    if (!bridge) return;
    for (const [slot, info] of openSlots) {
      try { bridge.onOpen?.(slot, info.owner, info.target, info.id, info.apply); } catch {}
    }
  }

  function open(owner, target, restore) {
    if (!owner) return null;
    // Storage normalizes IDs to lowercase. Preserve case-sensitive destination IDs.
    const id = 'composer-' + Array.from(new TextEncoder().encode(JSON.stringify(target)),
      b => b.toString(16).padStart(2, '0')).join('');
    let version = 0;
    const slot = { status: '', save, remove };
    function status(value) {
      slot.status = value;
      onStatus(slot);
    }
    enqueue(() => storage.getDraft(owner, id)).then(record => {
      if (!record || version) return;
      status('restored');
      restore(record);
    }).catch(() => { if (!version) status('failed'); });
    const apply = (record) => { if (!version && record) { status('restored'); restore(record); } };
    openSlots.set(slot, { owner, target, id, apply });
    try { bridge?.onOpen?.(slot, owner, target, id, apply); } catch {}


    function cancel() {
      version++;
      clearTimeout(pending.get(slot)?.timer);
      pending.delete(slot);
    }

    function remove() {
      cancel();
      const current = version;
      openSlots.delete(slot);
      try { bridge?.onRemoved?.(slot, owner, id); } catch {}
      return enqueue(() => storage.deleteDraft(owner, id)).then(() => {
        if (current === version) status('');
        return true;
      }).catch(() => {
        if (current === version) status('failed');
        return false;
      });
    }

    function save({ title = '', body = '', options, duration, selections, idempotencyKey }) {
      if (!title && !body && !options?.some(Boolean)) return remove();
      cancel();
      const current = version;
      const record = { id, kind: target[0], title, body, dirty: true,
        metadata: structuredClone({ options, duration, selections, idempotencyKey }) };
      status('saving');
      function write() {
        clearTimeout(pending.get(slot)?.timer);
        pending.delete(slot);
        return enqueue(() => storage.putDraft(owner, record)).then(() => {
          if (current === version) status('saved');
          if (current === version) { try { bridge?.onSaved?.(slot, owner, id); } catch {} }
        }).catch(() => {
          if (current === version) status('failed');
        });
      }
      pending.set(slot, { write, timer: setTimeout(write, 300) });
    }
    return slot;
  }

  async function flush() {
    await Promise.all([...pending.values()].map(entry => entry.write()));
    await tail;
  }

  async function logout(owner, choose) {
    await flush();
    if (!owner) return true;
    const drafts = await storage.listDrafts(owner).catch(() => null);
    if (drafts?.length === 0) return true;
    const choice = await choose({ needsChoice: true, count: drafts?.length });
    if (choice === 'discard') await storage.clearAccountData(owner, { deleteKey: true });
    return choice === 'discard' || choice === 'keep_encrypted';
  }

  async function flushAll() {
    await flush();
    await bridge?.flush?.();
  }

  async function exclusive(fn) {
    await flush();
    return enqueue(fn);
  }

  return { open, flush, logout, setBridge, flushAll, exclusive };
}
