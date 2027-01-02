import assert from 'node:assert/strict';
import { createForumUiApp } from '../src/forum_ui_app.mjs';
import { createPageController } from '../src/page_routes.mjs';
import { createSessionLifecycle } from '../src/session_lifecycle.mjs';
import { setCurrentLocale } from '../src/web_i18n.mjs';

setCurrentLocale('zh-Hant');
const account = { did: 'did:elix:account-settings', handle: 'hcchien', trust_tier: 0, verified_attributes: [] };
let loggedIn = true;
let logoutCalls = 0;
let failLogout = false;
let finishLogout;
const storageValues = new Map([['elix.focus.personal_theme', 'dark']]);
const storage = { getItem: key => storageValues.get(key) ?? null, setItem: (key, value) => storageValues.set(key, value), removeItem: key => storageValues.delete(key) };
const lifecycle = createSessionLifecycle({
  relayBaseUrl: 'https://elix.test', webOrigin: 'https://elix.test', storage,
  fetchImpl: async (url, options) => {
    if (url.endsWith('/api/v3/auth/me')) {
      return Response.json(loggedIn ? { account } : { error: 'session_required' }, { status: loggedIn ? 200 : 401 });
    }
    if (!loggedIn) return Response.json({ error: 'invalid_web_session' }, { status: 401 });
    assert.ok(url.endsWith('/api/v3/auth/logout'));
    assert.equal(options.method, 'POST');
    assert.equal(options.credentials, 'same-origin');
    logoutCalls++;
    if (failLogout) return Response.json({ error: 'unavailable' }, { status: 503 });
    await new Promise(resolve => { finishLogout = resolve; });
    loggedIn = false;
    return Response.json({ ok: true });
  },
});
// Keep the production V3 client; isolate the fallback after the cookie is revoked.
const root = { innerHTML: '', listeners: new Map(), contains: node => node?.parentElement === root,
  addEventListener: (name, callback) => root.listeners.set(name, callback), removeEventListener() {} };
const windowLike = { location: { hash: '#/sessions' }, dispatchesHashchange: false, addEventListener() {}, removeEventListener() {}, clearInterval() {} };
const adapter = { loadForumHome: async () => ({ boards: [], threads: [] }) };
const controller = createPageController({ getCurrentHash: () => windowLike.location.hash, sessionLifecycle: lifecycle, forumDataAdapter: adapter });
const app = createForumUiApp({ root, windowLike, pageController: controller, sessionLifecycle: lifecycle, storage });
const click = action => root.listeners.get('click')({ target: { parentElement: root, dataset: { action } }, preventDefault() {} });

await app.start();
assert.match(root.innerHTML, /帳號與驗證/);
assert.match(root.innerHTML, /hcchien/);
assert.match(root.innerHTML, /Lv\.0 一般帳號/);
assert.match(root.innerHTML, /data-action="sign-out"/);
assert.match(root.innerHTML, /提升帳號驗證等級/);
assert.match(root.innerHTML, /data-action="verify-oauth" data-provider="google"/);
assert.match(root.innerHTML, /data-action="verify-oauth" data-provider="github"/);
assert.doesNotMatch(root.innerHTML, /護照 NFC|passport/i);
assert.match(root.innerHTML, /進階驗證暫停受理/);
assert.match(root.innerHTML, /data-action="set-scene-theme"/);
assert.doesNotMatch(root.innerHTML, /本機身分|WALLET|RECOVERY|Lv\.1 基礎真人/);
assert.match(root.innerHTML, /class="mobile-tab" href="#\/sessions" aria-current="page"/);

account.trust_tier = 2;
account.verified_attributes = ['twn_citizen', 'age_18_plus', 'private_unknown_claim'];
await click('refresh-account');
assert.match(root.innerHTML, /Lv\.2 已驗證真人/);
assert.doesNotMatch(root.innerHTML, /data-action="verify-oauth"/);
assert.match(root.innerHTML, /台灣國籍/);
assert.doesNotMatch(root.innerHTML, /台灣公民資格已驗證/);
assert.match(root.innerHTML, /年滿 18 歲已驗證/);
assert.doesNotMatch(root.innerHTML, /private_unknown_claim/);
account.trust_tier = 0;
account.verified_attributes = [];
await click('refresh-account');
assert.match(root.innerHTML, /data-action="verify-oauth" data-provider="google"/);
assert.doesNotMatch(root.innerHTML, /台灣國籍/);

failLogout = true;
await assert.rejects(app.signOut());
assert.equal(lifecycle.getState().viewModel.authenticated, true);
assert.match(root.innerHTML, /帳號與驗證/);
failLogout = false;
const pending = app.signOut();
await Promise.resolve();
await app.signOut();
assert.equal(logoutCalls, 2, 'duplicate clicks do not send another logout');
finishLogout();
// Anonymous restore also probes the isolated legacy endpoint after V3 401.
await pending;
assert.equal(loggedIn, false);
assert.equal(lifecycle.getState().viewModel.authenticated, false);
assert.equal(lifecycle.getState().viewModel.error, null);
assert.equal(windowLike.location.hash, '#/');
assert.doesNotMatch(root.innerHTML, /data-action="sign-out"/);
assert.equal(storageValues.get('elix.focus.personal_theme'), 'dark');
app.stop();
console.log('ok - V3 account entry, qualification refresh, cookie logout, failure retry and duplicate prevention');
