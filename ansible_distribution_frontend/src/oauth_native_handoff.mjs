// The Issuer is the confidential provider client. This browser handoff carries
// only public authorization parameters; never an Elix bearer token or account.
export const NATIVE_OAUTH_KEY = 'elix.oauth.native';
const PROVIDERS = new Set(['https://accounts.google.com/o/oauth2/v2/auth', 'https://github.com/login/oauth/authorize']);
let webCallback = null;
export function takeWebOAuthCallback() {
  const result = webCallback;
  webCallback = null;
  return result;
}
export function captureOAuthHandoff({ windowLike, storage, now = Date.now() }) {
  const location = new URL(windowLike.location.href);
  const isStart = location.pathname === '/oauth/native';
  const params = isStart ? new URLSearchParams(location.hash.slice(1)) : location.searchParams;
  // Erase codes and public launch parameters before loading the main app.
  windowLike.history.replaceState(null, '', isStart ? '/oauth/native' : '/#/sessions');
  if (isStart) {
    const authorize = new URL(params.get('authorize_url'));
    const state = params.get('state');
    const expires = Number(params.get('expires'));
    if (['authorize_url', 'state', 'expires'].some(key => params.getAll(key).length !== 1) ||
        !PROVIDERS.has(authorize.origin + authorize.pathname) || authorize.username || authorize.password || authorize.hash ||
        !state || state.length > 512 || authorize.searchParams.getAll('state').length !== 1 || authorize.searchParams.get('state') !== state ||
        authorize.searchParams.getAll('redirect_uri').length !== 1 || authorize.searchParams.get('redirect_uri') !== `${location.origin}/oauth/callback` ||
        authorize.searchParams.get('response_type') !== 'code' || authorize.searchParams.get('code_challenge_method') !== 'S256' ||
        !Number.isFinite(expires) || expires <= now || expires > now + 15 * 60_000) throw new Error('oauth_invalid_handoff');
    storage.setItem(NATIVE_OAUTH_KEY, JSON.stringify({ state, expires }));
    return { kind: 'authorize', url: authorize.href };
  }
  const response = { code: params.get('code'), state: params.get('state'), error: params.get('error'),
    valid: ['code', 'state', 'error'].every(key => params.getAll(key).length <= 1) };
  let pending;
  try { pending = JSON.parse(storage.getItem(NATIVE_OAUTH_KEY)); } catch { /* ordinary web flow */ }
  if (pending?.state && pending.state === response.state) {
    storage.removeItem(NATIVE_OAUTH_KEY);
    if (!response.valid || !Number.isFinite(pending.expires) || pending.expires <= now ||
        Boolean(response.code) === Boolean(response.error) || (response.code?.length ?? 0) > 4096 ||
        (response.error?.length ?? 0) > 128) throw new Error('oauth_invalid_callback');
    const callback = new URL('elix://oauth/callback');
    callback.searchParams.set('state', response.state);
    callback.searchParams.set(response.error ? 'error' : 'code', response.error || response.code);
    return { kind: 'app', url: callback.href };
  }
  webCallback = response;
  return { kind: 'web' };
}
