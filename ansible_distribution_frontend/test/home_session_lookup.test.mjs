import assert from 'node:assert/strict';
import { createPageController, parseRoute } from '../src/page_routes.mjs';
import { createSessionLifecycle } from '../src/session_lifecycle.mjs';
import { createForumDataAdapter } from '../src/forum_data_adapter.mjs';

const v3 = '/api/v3/auth/me';
const legacy = '/api/v1/web-sessions/me';
const explore = '/api/v1/explore';
const home = '/api/v3/home';
const oldHome = '/api/v1/home';
const origin = 'https://elix.test';

function fixture(initialSessionLookup, accounts = {}, initialPublicFeed) {
  const requests = [];
  async function fetchImpl(url, options) {
    const { pathname, searchParams } = new URL(url);
    requests.push({ scope: searchParams.get('scope'), limit: searchParams.get("limit"), path: pathname, reader: searchParams.get('reader'), credentials: options.credentials });
    if (pathname === v3 || pathname === legacy) {
      const did = accounts[pathname];
      if (!did) return Response.json({ error: 'invalid_web_session' }, { status: 401 });
      return Response.json(pathname === v3 ? { account: { did } } : { subject_did: did, scopes: [] });
    }
    return Response.json({ items: [], boards: [] });
  }
  const config = { relayBaseUrl: origin, webOrigin: origin, fetchImpl };
  const controller = createPageController({
    initialSessionLookup, initialPublicFeed,
    sessionLifecycle: createSessionLifecycle(config),
    forumDataAdapter: createForumDataAdapter(config),
  });
  return {
    accounts,
    async load(hash = '#/') {
      requests.length = 0;
      const state = await controller.loadRoute(parseRoute(hash));
      const critical = requests.filter(r => [v3, legacy, explore, home, oldHome].includes(r.path));
      return { session: state.viewModel.session, paths: critical.map(r => r.path), last: critical.at(-1) };
    },
  };
}

for (const [lookup, accounts, paths, did] of [
  ['guest', {}, [explore], null],
  ['legacy', { [legacy]: 'did:key:a' }, [legacy, oldHome], 'did:key:a'],
  ['legacy', {}, [legacy, explore], null],
  [undefined, { [v3]: 'did:elix:b', [legacy]: 'did:key:a' }, [v3, home], 'did:elix:b'],
  [undefined, { [legacy]: 'did:key:a' }, [v3, legacy, oldHome], 'did:key:a'],
  [undefined, {}, [v3, legacy, explore], null],
]) {
  const result = await fixture(lookup, accounts).load();
  assert.deepEqual(result.paths, paths);
  assert.equal(result.session.subjectDid, did);
  assert.equal(result.last.credentials, paths.at(-1) === home ? 'same-origin' : 'omit');
  assert.equal(result.last.scope, did ? null : 'boards');
  assert.equal(result.last.reader, did);
  assert.equal(result.last.limit, '10');
}

// A new route must see the current cookie-backed identity, even on the same URL.
const page = fixture('guest');
await page.load();
page.accounts[v3] = 'did:elix:alice';
assert.equal((await page.load()).last.reader, 'did:elix:alice');
page.accounts[v3] = 'did:elix:bob';
assert.equal((await page.load()).last.reader, 'did:elix:bob');
delete page.accounts[v3];
assert.deepEqual((await page.load()).paths, [v3, legacy, explore]);
const login = fixture('guest', { [v3]: 'did:elix:bob' });
await login.load('#/login');
assert.deepEqual((await login.load()).paths, [v3, home]);
console.log('ok - initial home lookup skips only absent sessions and rechecks after navigation');

const seed = { items: [], next_cursor: 42, has_more: true };
const preview = fixture('guest', {}, seed);
assert.deepEqual((await preview.load()).paths, []);
assert.deepEqual((await preview.load()).paths, [v3, legacy, explore]);
for (const url of ['#/?cursor=4', '#/?sort=human_weighted', '#/?min_trust_tier=2']) {
  assert.deepEqual((await fixture('guest', {}, seed).load(url)).paths, [explore]);
}
const signedIn = fixture(undefined, { [v3]: 'did:elix:alice' }, seed);
assert.deepEqual((await signedIn.load()).paths, [v3, home]);
console.log('ok - SSR page is used once for the default guest feed only');

const next = await fixture('guest', {}, seed).load('#/?cursor=42');
assert.equal(next.last.limit, '50');
const failed = fixture('guest', {}, { unavailable: true });
assert.deepEqual((await failed.load()).paths, []);
assert.deepEqual((await failed.load()).paths, [v3, legacy, explore]);

// Compare rendered data on the same controller, including a signed-in empty
// account and logout. A public bootstrap must never fill a personal feed.
{
  let reader = 'did:elix:alice';
  const board = {entity_id:'board-thread', entity_type:'thread', board_id:'general'};
  const friend = {entity_id:'friend-note', entity_type:'note'};
  const config = {relayBaseUrl:origin, webOrigin:origin, fetchImpl:async (url, options) => {
    const {pathname, searchParams} = new URL(url);
    if (pathname === v3 && reader) return Response.json({account:{did:reader}});
    if ([legacy, v3].includes(pathname)) return Response.json({}, {status:401});
    if (pathname === home) {
      assert.equal(options.credentials, 'same-origin');
      return Response.json({items:reader === 'did:elix:alice' ? [friend] : []});
    }
    if (pathname === explore) {
      assert.equal(searchParams.get('scope'), 'boards');
      assert.equal(options.credentials, 'omit');
      return Response.json({items:[board]});
    }
    return Response.json({boards:[], items:[]});
  }};
  const controller = createPageController({
    initialPublicFeed:{items:[board]},
    sessionLifecycle:createSessionLifecycle(config),
    forumDataAdapter:createForumDataAdapter(config),
  });
  const ids = async () => (await controller.loadRoute(parseRoute('#/'))).viewModel.publicFeed.items.map(i => i.entity_id);
  assert.deepEqual(await ids(), ['friend-note']);
  reader = 'did:elix:bob';
  assert.deepEqual(await ids(), []);
  reader = null;
  assert.deepEqual(await ids(), ['board-thread']);
}
