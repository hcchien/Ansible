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
        !(await verifyCommunityCredential(result, session, now()))
      )
        throw Error('verification_pending');
      current(id);
      return result;
    } finally {
      for (const item of [grant.ticket, grant.request, grant.response]) item.fill(0);
    }
  }
  const refresh = setupWitnessPreview(root, {
    now,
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

// The expected Issuer and public key come from the isolated session provider,
// never from the credential or a public profile.
export async function verifyCommunityCredential(state, { did, issuer, verifyKey }, now) {
  const vc = state.credential;
  if (state.phase !== 'active') return vc === undefined;
  if (
    !vc ||
    !issuer ||
    !did ||
    !(verifyKey instanceof Uint8Array) ||
    verifyKey.length !== 32 ||
    Object.keys(vc).length !== 7 ||
    vc.type !== 'CommunityAttestationCredential' ||
    vc.issuer !== issuer ||
    vc.subject !== did ||
    state.until !== vc.valid_until ||
    !Number.isSafeInteger(vc.valid_from) ||
    !Number.isSafeInteger(vc.valid_until) ||
    vc.valid_from > now ||
    vc.valid_until <= now ||
    vc.valid_until - vc.valid_from !== 180 * 86400 ||
    typeof vc.status !== 'string' ||
    typeof vc.proof !== 'string' ||
    !/^[A-Za-z0-9_-]{43}$/.test(vc.status) ||
    !/^[A-Za-z0-9_-]{86}$/.test(vc.proof)
  )
    return false;
  const { type, subject, valid_from, valid_until, status } = vc;
  const bytes = new TextEncoder().encode(
    JSON.stringify({ type, issuer, subject, valid_from, valid_until, status }),
  );
  const sig = Uint8Array.from(atob(vc.proof.replaceAll('-', '+').replaceAll('_', '/')), (c) =>
    c.charCodeAt(0),
  );
  const key = await crypto.subtle.importKey('raw', verifyKey, 'Ed25519', false, ['verify']);
  return crypto.subtle.verify('Ed25519', key, sig, bytes);
}
