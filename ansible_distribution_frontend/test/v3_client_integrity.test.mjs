import assert from 'node:assert/strict';
import { createRecaptchaIntegrityProvider, buildRecaptchaProof } from '../src/v3_client_integrity.mjs';
await assert.rejects(createRecaptchaIntegrityProvider().execute('auth_login'), /site_key_unconfigured/);
assert.throws(() => buildRecaptchaProof(' '), /missing_token/);
const windowLike = {}, scripts = [], actions = [];
let id = 0, outcome = 'success';
const api = {
  ready(callback) { callback(); },
  async execute(key, { action }) {
    assert.equal(key, 'public-site-key'); actions.push(action);
    if (outcome === 'error') throw new Error('provider failed');
    if (outcome === 'pending') return new Promise(() => {});
    return `token-${++id}`;
  },
};
const provider = createRecaptchaIntegrityProvider({
  siteKey: 'public-site-key', windowLike,
  documentLike: {
    head: { appendChild: (script) => scripts.push(script) },
    createElement: () => ({ remove() { this.removed = true; } }),
  },
});
const blocked = provider.execute('auth_login');
assert.equal(scripts.length, 1); scripts[0].onerror();
await assert.rejects(blocked, /recaptcha_script_unavailable/);
assert.equal(scripts[0].removed, true);
const retry = provider.execute('auth_login');
assert.equal(scripts.length, 2);
assert.equal(scripts[1].src, 'https://www.google.com/recaptcha/enterprise.js?render=public-site-key');
// The bootstrap load event fires while only the ready queue exists. The
// asynchronously loaded SDK may replace that object before draining the queue.
let sdkReady;
windowLike.grecaptcha = { enterprise: { ready(callback) { sdkReady = callback; } } };
scripts[1].onload();
let settled = false;
retry.then(() => { settled = true; }, () => { settled = true; });
await new Promise(resolve => setImmediate(resolve));
assert.equal(settled, false, 'bootstrap load must wait for the full SDK');
assert.equal(scripts[1].removed, undefined);
const concurrentPrepare = provider.prepare();
assert.equal(scripts.length, 2, 'concurrent callers share the pending SDK load');
windowLike.grecaptcha.enterprise = api;
sdkReady();
assert.equal(await concurrentPrepare, api);
assert.deepEqual(await retry, { platform: 'web_recaptcha', token: 'token-1' });
assert.deepEqual(await provider.execute('auth_register'), { platform: 'web_recaptcha', token: 'token-2' });
assert.deepEqual(actions, ['auth_login', 'auth_register']);
assert.equal(scripts.length, 2);
outcome = 'error';
await assert.rejects(provider.execute('auth_login'), /recaptcha_execution_failed/);
outcome = 'pending';
await assert.rejects(createRecaptchaIntegrityProvider({siteKey:'public-site-key', recaptchaApi: api, timeoutMs: 1}).execute('auth_login'), /recaptcha_timeout/);
await assert.rejects(createRecaptchaIntegrityProvider({siteKey:'public-site-key', recaptchaApi: {ready() {}, execute() {}}, timeoutMs: 1}).prepare(), /recaptcha_timeout/);
console.log('ok - reCAPTCHA loading, retries, fresh actions, provider errors and timeouts');
