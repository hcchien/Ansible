import assert from 'node:assert/strict';
import { createOAuthVerificationFlow, OAUTH_VERIFICATION_STORAGE_KEY as key } from '../src/v3_oauth_verification_flow.mjs';

const now = 1_800_000_000_000;
const redirectUri = 'https://elix.cool/oauth/callback';
function fixture(href = 'https://elix.cool/#/sessions', values = new Map()) {
  const calls = [];
  const storage = { getItem: key => values.get(key) ?? null, setItem: (key, value) => values.set(key, value), removeItem: key => values.delete(key) };
  const windowLike = { location: { href, pathname: new URL(href).pathname, assign: url => calls.push({ redirect: url }) },
    history: { replaceState: (_, __, url) => calls.push({ clean: url }) } };
  const fetchImpl = async (url, options) => {
    calls.push({ url, options, body: JSON.parse(options.body) });
    if (url.endsWith('/start')) {
      const provider = JSON.parse(options.body).provider;
      const url = new URL(provider === 'google' ? 'https://accounts.google.com/o/oauth2/v2/auth' : 'https://github.com/login/oauth/authorize');
      url.searchParams.set('state', 'state-1');
      url.searchParams.set('redirect_uri', redirectUri);
      return Response.json({ state: 'state-1', authorize_url: url.href, expires_at: new Date(now + 600_000).toISOString() });
    }
    return Response.json({ trust_tier: 1 });
  };
  return { values, calls, storage, windowLike, flow: createOAuthVerificationFlow({ apiBaseUrl: 'https://elix.cool', windowLike, storage, fetchImpl, now: () => now }) };
}
const pending = () => new Map([[key, JSON.stringify({ provider: 'google', accountDid: 'account-a', state: 'state-1', expires: now + 600_000, redirectUri })]]);
for (const provider of ['google', 'github']) {
  const f = fixture();
  await f.flow.start({ provider, accountDid: 'account-a', integrityProvider: { execute: async action => { assert.equal(action, 'bind_oauth'); return { provider: 'web_recaptcha', token: 'proof' }; } } });
  assert.equal(f.calls[0].options.credentials, 'same-origin');
  assert.equal(f.calls[0].body.client_integrity.token, 'proof');
  assert.equal(JSON.parse(f.values.get(key)).provider, provider);
  assert.doesNotMatch(f.values.get(key), /proof|access_token|email/);
  assert.ok(f.calls[1].redirect);
}
{
  const f = fixture(`${redirectUri}?code=one-time-code&state=state-1`, pending());
  assert.deepEqual(f.calls, [{ clean: '/#/sessions' }], 'callback code removed before any fetch');
  assert.equal((await f.flow.complete({ accountDid: 'account-a' })).trust_tier, 1);
  assert.equal(f.calls[1].body.allow_transfer, false);
  assert.equal(f.calls[1].body.code, 'one-time-code');
  assert.equal(f.values.has(key), false);
  await assert.rejects(f.flow.complete({ accountDid: 'account-a' }), /oauth_state_invalid/);
}
for (const [query, account, expected] of [
  ['code=c&state=wrong', 'account-a', 'oauth_state_invalid'],
  ['code=c&state=state-1&state=state-1', 'account-a', 'oauth_state_invalid'],
  ['code=c&state=state-1', 'account-b', 'oauth_account_changed'],
  ['error=access_denied&state=state-1', 'account-a', 'oauth_cancelled'],
  ['state=state-1', 'account-a', 'oauth_invalid_response'],
]) {
  const f = fixture(`${redirectUri}?${query}`, pending());
  await assert.rejects(f.flow.complete({ accountDid: account }), new RegExp(expected));
  assert.equal(f.calls.length, 1, 'invalid callback sends no API request');
  assert.equal(f.values.size, 0);
}
{
  const values = pending();
  const item = JSON.parse(values.get(key)); item.expires = now;
  values.set(key, JSON.stringify(item));
  const f = fixture(`${redirectUri}?code=c&state=state-1`, values);
  await assert.rejects(f.flow.complete({ accountDid: 'account-a' }), /oauth_state_expired/);
}
console.log('ok - OAuth redirects, integrity proof, callback cleanup, account binding, expiry, cancellation and replay');
