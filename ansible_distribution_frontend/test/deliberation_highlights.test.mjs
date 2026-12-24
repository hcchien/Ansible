import test from 'node:test';
import assert from 'node:assert/strict';
import { highlightsHtml } from '../src/deliberation_highlights.mjs';

test('two ranked public lists, bounded, escaped and linked to standalone topics', () => {
  const rows = Array.from({length: 7}, (_,i) => ({
    id: '00000000-0000-4000-8000-00000000000'+i, title: '<em>議題'+i+'</em>',
  }));
  const html = highlightsHtml({enabled:true, latest:[{id:'../review',title:'bad'},...rows],hot:rows.toReversed()},true);
  assert.equal(html.match(/<li\b/g).length,10);
  assert.match(html,/最新話題.*議題0.*議題4.*熱門話題.*議題6.*議題2/s);
  assert.match(html,/href="\/deliberations\/00000000-0000-4000-8000-000000000006"/);
  assert.doesNotMatch(html,/bad|<em>|\/boards/);
});
test('empty, disabled and error states', () => {
  assert.equal(highlightsHtml({enabled:false},true),'');
  assert.match(highlightsHtml(null,true),/暫時無法載入/);
  assert.match(highlightsHtml({enabled:true,latest:[],hot:[]},false),/No open topics/);
});

test('the leading topic shows its public question, deadline and safe link', () => {
  const html = highlightsHtml({enabled:true,hot:[],latest:[{
    id:'00000000-0000-4000-8000-000000000001', title:'交通',
    prompt:'如何改善 <script> 交通？', closes_at:'2030-01-01T04:00:00Z',
  }]},true);
  assert.match(html,/如何改善 &lt;script&gt; 交通？/);
  assert.match(html,/截止 2030\/01\/01 12:00/);
  assert.match(html,/看看話題/);
});
