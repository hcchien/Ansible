/**
 * Web P0 Client Integrity Gate helper (Cloudflare Turnstile).
 *
 * Collects a single-use Turnstile token for gated operations (`auth_register`,
 * `auth_login`, `bind_phone`, `verify_document`, `create_board`) without
 * storing any device fingerprint or PII in browser storage.
 */

export const WEB_TURNSTILE_PLATFORM = 'web_turnstile';

export function buildTurnstileProof(token) {
  const trimmed = typeof token === 'string' ? token.trim() : '';
  if (!trimmed) {
    throw new Error('turnstile_missing_token');
  }
  return {
    platform: WEB_TURNSTILE_PLATFORM,
    token: trimmed,
  };
}

export function createTurnstileIntegrityProvider({
  siteKey,
  turnstileApi = globalThis.turnstile,
  container = null,
} = {}) {
  return {
    platform: WEB_TURNSTILE_PLATFORM,
    isAvailable() {
      return Boolean(siteKey && turnstileApi && typeof turnstileApi.render === 'function');
    },
    async execute(action) {
      if (!siteKey) {
        throw new Error('turnstile_site_key_unconfigured');
      }
      if (!turnstileApi || typeof turnstileApi.render !== 'function') {
        throw new Error('turnstile_widget_unavailable');
      }
      const target = container ?? globalThis.document?.body;
      if (!target) {
        throw new Error('turnstile_container_unavailable');
      }

      const token = await new Promise((resolve, reject) => {
        turnstileApi.render(target, {
          sitekey: siteKey,
          action,
          execution: 'execute',
          callback: (value) => resolve(value),
          'error-callback': (code) => reject(new Error(`turnstile_error:${code ?? 'unknown'}`)),
          'expired-callback': () => reject(new Error('turnstile_token_expired')),
        });
      });

      return buildTurnstileProof(token);
    },
  };
}
