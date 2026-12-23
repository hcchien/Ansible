import test from 'node:test';
import assert from 'node:assert/strict';
import { highlightsHtml } from '../src/deliberation_highlights.mjs';

test('two ranked public lists, bounded, escaped and linked to standalone topics', () => {
  const rows = Array.from({length: 7}, (_,i) => ({
    id: '00000000-0000-4000-8000-00000000000'+i, title: '<em>議題'+i+'</em>',
  }));
  const html = highlightsHtml({enabled:true, latest:[{id:'../review',title:'bad'},...rows],hot:rows.toReversed()},true);
  assert.equal(html.match(/<li>/g).length,10);
  assert.match(html,/最新審議.*議題0.*議題4.*熱門審議.*議題6.*議題2/);
  assert.match(html,/href="\/deliberations\/00000000-0000-4000-8000-000000000006"/);
  assert.doesNotMatch(html,/bad|<em>|\/boards/);
});
test('empty, disabled and error states', () => {
  assert.equal(highlightsHtml({enabled:false},true),'');
  assert.match(highlightsHtml(null,true),/暫時無法載入/);
  assert.match(highlightsHtml({enabled:true,latest:[],hot:[]},false),/No open topics/);
});
