import assert from 'node:assert/strict';
import {createForumDataAdapter} from '../src/forum_data_adapter.mjs';
import {createWebNotificationReadStore} from '../src/web_notifications.mjs';
import {parseRoute, routeToHash} from '../src/page_routes.mjs';

const values = new Map();
const storage = {getItem: (key) => values.get(key) ?? null, setItem: (key, value) => values.set(key, value)};
const reads = createWebNotificationReadStore({storage});
reads.markRead('old', 'reply:one');
reads.markRead('new', 'mention:two');
reads.markRead('unrelated', 'reply:secret');
assert.deepEqual(new Set(reads.migrateReadIds('new', ['old'])), new Set(['reply:one', 'mention:two']));
assert.deepEqual(reads.readIds('old'), ['reply:one']);
assert.deepEqual(new Set(reads.migrateReadIds('new', ['old'])), new Set(['reply:one', 'mention:two']));

const calls = [];
const adapter = createForumDataAdapter({relayBaseUrl: 'https://relay.example', storage,
  fetchImpl: async (url, options) => {
    calls.push({url: String(url), options});
    return new Response(JSON.stringify({account_did: 'new', source_dids: ['old'], has_more: true, next_cursor: 'next',
      items: [{id: 'reply:one', type: 'reply_to_thread'}, {id: 'reply:three', type: 'reply_to_thread'}]}),
    {status: 200, headers: {'content-type': 'application/json'}});
  },
});
const sessionViewModel = {authenticated: true, subjectDid: 'new', authRail: 'v3_hosted'};
const page = await adapter.loadNotifications({sessionViewModel, cursor: 'cursor/value'});
assert.equal(page.items[0].isRead, true);
assert.equal(page.items[1].isRead, false);
assert.equal(page.unreadCount, 1);
assert.equal(page.nextCursor, 'next');
assert.equal(calls.length, 1);
assert.match(calls[0].url, /\/api\/v3\/notifications\?cursor=cursor%2Fvalue$/);
assert.equal(calls[0].options.credentials, 'same-origin');
assert.equal(calls[0].options.body, undefined); // Read state never uploaded.
await assert.rejects(adapter.loadNotifications({sessionViewModel: {...sessionViewModel, subjectDid: 'unrelated'}}), /notification_account_mismatch/);
const route = parseRoute('#/notifications?cursor=a%2Fb');
assert.equal(route.params.cursor, 'a/b');
assert.equal(routeToHash(route), '#/notifications?cursor=a%2Fb');
console.log('notification mapping tests passed');
