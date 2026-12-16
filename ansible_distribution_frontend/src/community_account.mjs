import { exchangeWitness } from './community_exchange.mjs';
import { setupWitnessPreview } from './community_badge.mjs';

function token(bytes) {
  return btoa(String.fromCharCode(...bytes))
    .replaceAll('+', '-')
    .replaceAll('/', '_')
    .replace(/=+$/, '');
}

// Keep the account, signer and grant provider in one session. The root is
// private account UI. No public profile or SSR data is used as authority.
export function mountCommunityAccount(root, session) {
  const {
    did,
    device,
    sign,
    authorize,
    post,
    read,
    onAccountChange,
    now = () => Math.floor(Date.now() / 1000),
  } = session;
  let disposed = false,
    epoch = 0;
  const current = (id) => {
    if (disposed || document.hidden || !navigator.onLine || id !== epoch)
      throw Error('verification_pending');
  };
  async function invoke(action, version, visible) {
    const id = epoch;
    current(id);
    const command = { action };
    if (action !== 'me') {
      const body = {
        at: now(),
        action,
        intent_id: token(crypto.getRandomValues(new Uint8Array(32))),
        version,
      };
      if (visible) body.public = true;
      const raw = JSON.stringify(['elix:cv:v1', did, device, body]).replace(
        /[<>&\u2028\u2029]/g,
        (c) => '\\u' + c.charCodeAt(0).toString(16).padStart(4, '0'),
      );
      const signature = await sign(new TextEncoder().encode(raw));
      current(id);
      if (signature.length !== 64) throw Error('verification_pending');
      Object.assign(command, body, { signature: token(signature) });
      if (action === 'visibility') command.public = visible;
    }
    const grant = await authorize(action);
    try {
      current(id);
      const result = await exchangeWitness(command, grant, post, now);
      current(id);
      if (
        result.error ||
        !Number.isSafeInteger(result.version) ||
        (result.credential && result.credential.subject !== did)
      )
        throw Error('verification_pending');
      return result;
    } finally {
      for (const item of [grant.ticket, grant.request, grant.response]) item.fill(0);
    }
  }
  const refresh = setupWitnessPreview(root, {
    me: () => invoke('me'),
    read,
    visibility: (visible, version) => invoke('visibility', version, visible),
    revoke: (version) => invoke('revoke', version),
  });
  function invalidate() {
    epoch++;
    refresh.invalidate();
  }
  function resume() {
    invalidate();
    if (!disposed && !document.hidden && navigator.onLine) void refresh();
  }
  function dispose() {
    if (disposed) return;
    disposed = true;
    invalidate();
    unsubscribe?.();
    document.removeEventListener('visibilitychange', resume);
    window.removeEventListener('offline', invalidate);
    window.removeEventListener('online', resume);
    window.removeEventListener('pagehide', invalidate);
    window.removeEventListener('pageshow', resume);
  }
  let unsubscribe;
  unsubscribe = onAccountChange(dispose);
  if (disposed) {
    unsubscribe?.();
    return dispose;
  }
  document.addEventListener('visibilitychange', resume);
  window.addEventListener('offline', invalidate);
  window.addEventListener('online', resume);
  window.addEventListener('pagehide', invalidate);
  window.addEventListener('pageshow', resume);
  resume();
  return dispose;
}
