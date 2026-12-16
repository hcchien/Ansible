import { takeWebOAuthCallback } from './oauth_native_handoff.mjs';
import { startV3OAuthVerification, completeV3OAuthVerification } from './v3_verification_client.mjs';

export const OAUTH_VERIFICATION_STORAGE_KEY = 'elix.oauth.verification';
const PROVIDER_URLS = {
  google: 'https://accounts.google.com/o/oauth2/v2/auth',
  github: 'https://github.com/login/oauth/authorize',
};

// Capture the one-time code in memory before mounting the app or loading the
// integrity SDK. Only state/account metadata is stored, scoped to this tab.
export function createOAuthVerificationFlow({
  apiBaseUrl, windowLike = globalThis.window,
  storage = windowLike?.sessionStorage, fetchImpl = globalThis.fetch,
  now = () => Date.now(),
} = {}) {
  let callback = takeWebOAuthCallback();
  const location = windowLike.location;
  const origin = new URL(location.href).origin;
  const redirectUri = `${origin}/oauth/callback`;
  if (location.pathname === '/oauth/callback') {
    const params = new URL(location.href).searchParams;
    callback = { code: params.get('code'), state: params.get('state'), error: params.get('error'),
      valid: ['code', 'state', 'error'].every(key => params.getAll(key).length <= 1) };
    windowLike.history.replaceState(null, '', '/#/sessions');
  }

  return {
    hasCallback: () => callback !== null,
    async start({ provider, accountDid, integrityProvider }) {
      if (!Object.hasOwn(PROVIDER_URLS, provider) || !accountDid) throw new Error('oauth_invalid_request');
      if (!storage) throw new Error('oauth_storage_unavailable');
      // Check availability before sending the user away.
      storage.setItem(OAUTH_VERIFICATION_STORAGE_KEY, '{}');
      storage.removeItem(OAUTH_VERIFICATION_STORAGE_KEY);
      if (!integrityProvider) throw new Error('recaptcha_site_key_unconfigured');
      await integrityProvider.prepare?.();
      const result = await startV3OAuthVerification({ apiBaseUrl, provider, redirectUri,
        clientIntegrity: await integrityProvider.execute('bind_oauth'), fetchImpl });
      const url = new URL(result.authorize_url);
      const expires = Date.parse(result.expires_at);
      if (`${url.origin}${url.pathname}` !== PROVIDER_URLS[provider] || url.username || url.password || url.hash ||
          !result.state || url.searchParams.get('state') !== result.state ||
          url.searchParams.get('redirect_uri') !== redirectUri ||
          !Number.isFinite(expires) || expires <= now() || expires > now() + 15 * 60_000) {
        throw new Error('oauth_invalid_response');
      }
      storage.setItem(OAUTH_VERIFICATION_STORAGE_KEY, JSON.stringify({
        provider, accountDid, state: result.state, expires, redirectUri,
      }));
      windowLike.location.assign(url.href);
    },
    async complete({ accountDid }) {
      const response = callback;
      callback = null;
      const raw = storage?.getItem(OAUTH_VERIFICATION_STORAGE_KEY);
      storage?.removeItem(OAUTH_VERIFICATION_STORAGE_KEY);
      let pending;
      try { pending = JSON.parse(raw); } catch { /* handled below */ }
      if (!response?.valid || !pending || !Object.hasOwn(PROVIDER_URLS, pending.provider) ||
          !response.state || response.state !== pending.state || pending.redirectUri !== redirectUri) {
        throw new Error('oauth_state_invalid');
      }
      if (!Number.isFinite(pending.expires) || pending.expires <= now()) throw new Error('oauth_state_expired');
      if (!accountDid || accountDid !== pending.accountDid) throw new Error('oauth_account_changed');
      if (response.error) throw new Error(response.error === 'access_denied' ? 'oauth_cancelled' : 'oauth_exchange_failed');
      if (!response.code || response.code.length > 4096) throw new Error('oauth_invalid_response');
      return completeV3OAuthVerification({ apiBaseUrl, provider: pending.provider,
        code: response.code, state: response.state, redirectUri, allowTransfer: false, fetchImpl });
    },
  };
}
