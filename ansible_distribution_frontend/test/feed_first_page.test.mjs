import test from 'node:test';
import assert from 'node:assert/strict';
import { createForumDataAdapter } from '../src/forum_data_adapter.mjs';
import { createPageController, parseRoute, routeToHash } from '../src/page_routes.mjs';
import { renderPageBody } from '../src/forum_page_renderers.mjs';

const signedIn = {authenticated:true, authRail:'v3_hosted', subjectDid:'did:elix:fixture', capabilities:{}};
const signedOut = {authenticated:false, capabilities:{}};
const board = {board_id:1, hosted_board_id:'general', title:'General'};
const base = 'https://fixture.test';
const allRows = Array.from({length:65}, (_, index) => {
  const seq = 65 - index;
  return {entity_type:'thread', entity_id:'thread-' + seq, publication_id:'pub-' + seq,
    log_id:seq, board_id:'general', author_did:signedIn.subjectDid,
    created_at:'2026-12-16T00:00:00Z', payload:{title:'Post ' + seq}, engagement_loaded:false};
});

function setup({session = signedIn, hostedBoards = async () => ({boards:[board]})} = {}) {
  const reads = [];
  const requests = [];
  const adapter = createForumDataAdapter({
    relayBaseUrl:base, appViewBaseUrl:base,
    forumHostClient:{
      fetchForumHostInfo:async () => ({}),
      fetchHostedBoards:() => {requests.push('metadata'); return hostedBoards();},
    },
    fetchImpl:async (input, opts) => {
      const {pathname, searchParams:p} = new URL(input);
      if (['/api/v3/home','/api/v1/board-feed'].includes(pathname)) {
        requests.push(pathname);
        reads.push({pathname, p, credentials:opts.credentials});
        const visible = p.get('board_id') === 'restricted' ? [] :
          allRows.filter(row => !p.has('cursor') || row.log_id < Number(p.get('cursor')));
        const items = visible.slice(0, Number(p.get('limit')));
        return Response.json({items, next_cursor:items.at(-1)?.log_id ?? null, has_more:visible.length > items.length});
      }
      if (pathname === '/api/v1/engagement') return Response.json({items:[]});
      return Response.json({});
    },
  });
  const controller = createPageController({forumDataAdapter:adapter,
    sessionLifecycle:{restore:async () => ({viewModel:session})}});
  return {controller, reads, requests};
}

test('signed-in home keeps the authenticated feed, cursors and ranking with a 10-row first page', async () => {
  const {controller, reads} = setup();
  const first = await controller.loadRoute(parseRoute('#/?sort=human_weighted&min_trust_tier=2'));
  assert.equal(first.viewModel.publicFeed.items.length, 10);
  assert.equal(first.viewModel.publicFeed.nextCursor, 56);
  assert.equal(reads[0].pathname, '/api/v3/home');
  assert.equal(reads[0].credentials, 'same-origin');
  assert.equal(reads[0].p.get('sort'), 'human_weighted');
  assert.equal(reads[0].p.get('min_trust_tier'), '2');
  assert.equal(reads[0].p.get('include_engagement'), 'false');
  const next = await controller.loadRoute(parseRoute('#/?sort=human_weighted&min_trust_tier=2&cursor=56'));
  assert.equal(next.viewModel.publicFeed.items.length, 50);
  assert.equal(next.viewModel.publicFeed.items[0].entity_id, 'thread-55');
  assert.equal(reads[1].p.get('cursor'), '56');
});

test('a public board starts metadata alongside its feed, renders despite slow metadata, and paginates without gaps', async () => {
  let release;
  const wait = new Promise(resolve => {release = resolve;});
  const {controller, reads, requests} = setup({hostedBoards:() => wait});
  const first = await controller.loadRoute(parseRoute('#/boards/general'));
  assert.deepEqual(requests.slice(0, 2), ['/api/v1/board-feed', 'metadata']);
  assert.equal(first.viewModel.threads.length, 10);
  assert.equal(reads[0].credentials, 'omit');
  assert.equal(reads[0].p.get('content_only'), 'true');
  assert.equal(reads[0].p.get('roots_only'), 'true');
  assert.equal(reads[0].p.get('include_engagement'), 'false');
  assert.match(renderPageBody(first.viewModel), /href="#\/boards\/general\?cursor=56"/);
  release({boards:[board]});
  const route = parseRoute('#/boards/general?cursor=56');
  assert.equal(routeToHash(route), '#/boards/general?cursor=56');
  assert.equal(routeToHash(parseRoute('#/boards/general?cursor=invalid')), '#/boards/general');
  const next = await controller.loadRoute(route);
  assert.equal(next.viewModel.threads.length, 50);
  assert.equal(new Set([...first.viewModel.threads, ...next.viewModel.threads].map(row => row.id)).size, 60);
  assert.ok(next.viewModel.threads.some(row => row.id === 'thread-55'));
  assert.match(renderPageBody(next.viewModel), /href="#\/boards\/general"/);
});

test('a restricted board does not borrow another board’s feed for a signed-out or signed-in viewer', async () => {
  for (const session of [signedOut, signedIn]) {
    const {controller, reads} = setup({session});
    await controller.loadRoute(parseRoute('#/boards/general'));
    const restricted = await controller.loadRoute(parseRoute('#/boards/restricted'));
    assert.deepEqual(restricted.viewModel.threads, []);
    assert.equal(restricted.viewModel.boardFeed.hasMore, false);
    assert.equal(reads[1].p.get('board_id'), 'restricted');
    assert.equal(reads[1].credentials, 'omit');
  }
});
