import { createRequire } from 'node:module';
import { readFileSync, writeFileSync } from 'node:fs';
import assert from 'node:assert/strict';
const { chromium } = createRequire(import.meta.url)('playwright-core');
const [base, out] = process.argv.slice(2);
const browser = await chromium.launch({channel:'chrome',headless:true,chromiumSandbox:true});
const checks = [];
try {
  const page = await browser.newPage({viewport:{width:390,height:844},locale:'zh-TW'});
  page.setDefaultTimeout(20000);
  const errors = [];
  page.on('pageerror', e => errors.push(e.name));
  page.on('request', r => {
    if (/\/api\/v3\/(deliberations|boards\/[^/]+\/taste\/)/.test(r.url())) errors.push('unexpected pilot request');
  });
  const paths = ['','runtime-config.js','privacy','terms','api/v3/content/comment/f62c47d9-daa8-4951-9e74-68cf2dba65c2',
    ...['main.mjs','styles.css','forum_page_renderers.mjs','session_lifecycle.mjs','web_i18n.mjs','taste_panel.mjs','consensus_view.mjs','community_badge.mjs'].map(name=>'src/'+name)];
  for(const path of paths){
    const response = await page.request.get(base+'/'+path);
    assert.equal(response.status(),200,path);
    if(path==='') assert.match(await response.text(),/id="forum-root"/);
    if(path.startsWith('src/')){
      assert.ok((await response.body()).equals(readFileSync('ansible_distribution_frontend/'+path)),path);
      assert.match(response.headers()['cache-control'],/no-store/);
    }
    if(path.startsWith('api/')) assert.equal((await response.json()).content.entity_type,'comment');
    if(path==='runtime-config.js') assert.match(await response.text(),/"discussionPilots":false/);
    checks.push(path || '/');
  }
  await page.goto(base+'/',{waitUntil:'domcontentloaded'});
  await page.locator('a[href="#/login"]').first().waitFor({state:'attached'});
  assert.ok(await page.evaluate(()=>!customElements.get('elix-taste')&&!customElements.get('elix-consensus')));
  checks.push('home');
  await page.goto(base+'/#/login');
  await page.locator('#v3-login-title, #login-title').first().waitFor({state:'attached'});
  checks.push('login');
  assert.deepEqual(errors,[]);
  writeFileSync(out,JSON.stringify({base,checks,errors},null,2)+'\n');
  console.log(base,checks.length,'checks passed');
} finally {await browser.close();}
