import assert from 'node:assert/strict';
import { loginV3Passkey } from '../src/v3_hosted_auth_client.mjs';
import { normalizeFrontendError, ERROR_TYPES } from '../src/error_taxonomy.mjs';
import { describeError } from '../src/forum_ui_text.mjs';
import { setCurrentLocale } from '../src/web_i18n.mjs';

// Exercise actual HTTP decoding through the login client, then the same error
// normalization/presentation used by the login screen. All credentials are fixtures.
for (const [code, type] of [
  ['unknown_credential', ERROR_TYPES.passkeyUnknown],
  ['credential_account_mismatch', ERROR_TYPES.passkeyRejected],
  ['invalid_assertion', ERROR_TYPES.passkeyRejected],
  ['sign_count_replay', ERROR_TYPES.passkeyRejected],
  ['invalid_challenge', ERROR_TYPES.challengeExpired],
  ['expired_challenge', ERROR_TYPES.challengeExpired],
  ['consumed_challenge', ERROR_TYPES.challengeExpired],
]) {
  let verifies = 0;
  await assert.rejects(loginV3Passkey({
    relayBaseUrl: 'https://relay.example',
    clientIntegrity: { platform: 'web_recaptcha', token: 'fixture' },
    credentialsApi: { async get() {
      const bytes = new Uint8Array([1, 2, 3]).buffer;
      return { id: 'AQID', rawId: bytes, response: {
        clientDataJSON: bytes, authenticatorData: bytes, signature: bytes,
      } };
    } },
    fetchImpl: async (url) => {
      const verify = String(url).endsWith('/login/verify');
      if (verify) verifies++;
      const body = verify ? { error: code } : {
        challenge_id: 'fixture', publicKey: { challenge: 'AQID', rpId: 'example' },
      };
      return { ok: !verify, status: verify ? 401 : 200, json: async () => body };
    },
  }), error => {
    const normalized = normalizeFrontendError(error);
    assert.equal(normalized.type, type);
    assert.equal(normalized.code, code);
    for (const locale of ['zh-Hant', 'en']) {
      setCurrentLocale(locale);
      const view = describeError(normalized);
      assert.doesNotMatch(view.title + view.message, /工作階段|session expired|error\./i);
      assert.match(view.title, /Passkey|驗證請求|Sign-in request/);
    }
    return true;
  });
  assert.equal(verifies, 1, 'must not retry or register automatically');
}
setCurrentLocale('zh-Hant');
assert.equal(describeError({ type: ERROR_TYPES.sessionExpired }).title, '工作階段已失效');
console.log('ok - login failures retain their reason instead of claiming session expiry');
