import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { renderPageBody } from '../src/forum_page_renderers.mjs';
import { buildAppViewModel, PAGE_IDS } from '../src/state_model.mjs';

const css = (await readFile(new URL('../src/styles.css', import.meta.url), 'utf8')).replace(/\/\*[\s\S]*?\*\//g, '');
const rules = [...css.matchAll(/([^{}]+)\{([^{}]*)\}/g)].map((m) => ({
  selector: m[1].trim().replace(/\s+/g, ' '),
  body: m[2],
}));
function body(selector) {
  const found = rules.filter((r) => r.selector === selector);
  assert.ok(found.length, 'missing rule ' + selector);
  return found[found.length - 1].body;
}

const row = body('.social-home :is(.timeline-item, .post)');
assert.match(row, /display:\s*block;/);
assert.match(row, /margin:\s*0;/);
assert.match(row, /border:\s*0;/);
assert.match(row, /border-bottom:\s*\.5px solid var\(--border\);/);
assert.match(row, /border-radius:\s*0;/);
assert.match(row, /box-shadow:\s*none;/);
assert.match(row, /background:\s*var\(--surface\);/);
assert.match(row, /padding:\s*14px var\(--feed-x\) 6px;/);
assert.match(body('.social-home :is(.timeline-item .timeline-item-body > h2, .post .heading)'), /-webkit-line-clamp:\s*2;/);
assert.match(body('.social-home .timeline-item .timeline-item-body > :is(h2, p), .social-home .post :is(.heading, .text)'), /-webkit-line-clamp:\s*3;/);
assert.match(body('.social-home .post > .lane'), /display:\s*none;/);
assert.match(css, /@media \(min-width: 1200px\)\s*\{\s*\.cols\.social-home\s*\{[^}]*grid-template-columns:\s*220px minmax\(0, 640px\) 280px;/);
assert.match(css, /@media \(min-width: 768px\) and \(max-width: 1199px\)\s*\{\s*\.cols\.social-home\s*\{[^}]*grid-template-columns:\s*200px minmax\(0, 1fr\);/);
assert.match(body('.forum-shell[data-page-id="home"] :is(.searchbox, .command-nav, .route-title, .mobile-tabbar)'), /display:\s*none;/);
assert.match(body('.cols .feed-filter'), /display:\s*inline-flex;/);
assert.match(body('.cols .feed-filter .secondary-action.is-selected'), /border-color:\s*var\(--accent\);/);
assert.match(body('.cols .feed-filter .secondary-action'), /min-height:\s*44px;/);
assert.match(body('.social-home .content-info-trigger'), /min-width:\s*44px;\s*min-height:\s*44px;/);
assert.match(body('.social-home elix-deliberations:not([nav], :empty), .social-home .featured-consensus-card'), /border-radius:\s*var\(--page-radius\);/);

const items = Array.from({ length: 6 }, (_, i) => ({
  entity_type: 'thread', entity_id: 't' + i, board_id: 'general',
  author_did: 'did:example:' + i, author_display_name: 'Author ' + i,
  trust_tier: i % 3, created_at: '2026-12-30T10:00:00Z',
  payload: { title: 'Title ' + i, content: 'Body ' + i },
}));
const html = renderPageBody(buildAppViewModel({
  route: { pageId: PAGE_IDS.home, params: {} }, session: { authenticated: false },
  forum: { boards: [{ id: 'general', slug: 'general', title: 'General' }], publicFeed: { items, hasMore: true, nextCursor: 'next' } },
}), { hideFeaturedConsensus: true });
const cards = html.match(/<article class="standalone-content-card timeline-item"[\s\S]*?<\/article>/g) ?? [];
assert.equal(cards.length, 6);
for (const [i, card] of cards.entries()) {
  const header = card.match(/<header>([\s\S]*?)<\/header>/)[1];
  const author = header.indexOf('class="did-handle');
  const board = header.indexOf('class="post-board-source"');
  const time = header.indexOf('<time');
  assert.ok(author >= 0 && author < board && board < time, 'author, board and time reading order');
  assert.equal((card.match(/class="post-board-source"/g) ?? []).length, 1);
  if (i % 3 === 0) assert.doesNotMatch(header, /class="trust-badge /);
  else {
    const badge = header.indexOf('class="trust-badge ');
    assert.ok(author < badge && badge < board);
  }
}
assert.ok(html.indexOf('data-feed-id="thread:t4"') < html.indexOf('<elix-deliberations>'));
assert.ok(html.indexOf('<elix-deliberations>') < html.indexOf('data-feed-id="thread:t5"'));
assert.match(html, /class="feed-filter" role="group"/);
console.log('ok - I4 home feed layout, filters and reading order');
