import test from 'node:test';
import assert from 'node:assert/strict';
import { preview, sourceLink } from '../src/editorial_review.mjs';
import { directory, summary } from '../src/consensus_view.mjs';

test('directory only links to review on the configured board, never embeds drafts', () => {
  const board = { id: 'local', title: '交通', topics: [], drafts: [{ title: 'hidden' }] };
  assert.doesNotMatch(directory({ boards: [board] }), /review=1|hidden/);
  const html = directory({ boards: [{ ...board, editorial: true }] });
  assert.match(html, /\/boards\/local\/deliberations\?review=1/);
  assert.doesNotMatch(html, /hidden/);
});

test('preview escapes untrusted text and only lists cited public links', () => {
  const page = preview(
    {
      board: '政策',
      handle: 'reviewer',
      refs: ['A', 'B'],
      rationale: 'private',
      evidence: {
        A: { url: 'https://a.example.org', text: '<script>' },
        B: { url: 'https://b.example.org', text: '新聞' },
        C: { url: 'https://c.example.org', text: 'private' },
      },
    },
    {
      title: '</h2><img>',
      prompt: '問題',
      context: '背景',
      anchor_text: '政策',
      seed_statements: ['一句', '二句', '三句'],
    },
    '2026-12-24T00:00:00Z',
  );
  assert.match(page, /a\.example\.org/);
  assert.match(page, /b\.example\.org/);
  assert.match(page, /AI 協作/);
  assert.doesNotMatch(page, /private|<script>|<img>|c\.example\.org/);
  for (const url of ['javascript:void(0)', 'https://x:y@example.org', 'http://example.org']) {
    assert.doesNotMatch(sourceLink('A', { url }), /href/);
  }
});

test('published topic labels AI assistance and reviewer', () => {
  const html = summary({
    board: 'local',
    id: 'topic',
    status: 'collecting',
    host: '主持人',
    ai_assisted: true,
    source_urls: [],
    statements: [],
    report: { cohort: 'all_accounts', status: 'insufficient', items: [], reason_codes: [] },
  });
  assert.match(html, /AI 協作 · 由 主持人 審定發布/);
});

test('public deliberation uses a separate review page without board enrollment',()=>{
 const html=directory({boards:[{id:'elix:public',standalone:true,editorial:true,topics:[]}]});
 assert.match(html,/href="\/deliberations\/review"/);
 assert.doesNotMatch(html,/\/boards\/|create=1/);
});
