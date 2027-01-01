import { registerHighlights } from './deliberation_highlights.mjs';

import { featuredAfterHighlights } from './featured_consensus.mjs';
import {registerLocalDraft} from './local_draft.mjs';
import {registerCompanions} from './companions.mjs';
import {registerTaste} from './taste_panel.mjs';
import { createForumDataAdapter } from './forum_data_adapter.mjs';
import { createForumUiApp } from './forum_ui_app.mjs';
import { createPageController } from './page_routes.mjs';
import { createSessionLifecycle } from './session_lifecycle.mjs';
import { resolveFrontendRuntimeConfig } from './runtime_config.mjs';
import { setCurrentLocale } from './web_i18n.mjs';
import { createRecaptchaIntegrityProvider } from './v3_client_integrity.mjs';
import { createOAuthVerificationFlow } from './v3_oauth_verification_flow.mjs';

const root = document.querySelector('#forum-root');

if (!root) {
  throw new Error('Missing #forum-root mount element');
}

const { relayBaseUrl, relayOrigin, webOrigin, locale, recaptchaSiteKey, notificationPollIntervalMs } = resolveFrontendRuntimeConfig({
  location: window.location,
  storage: localStorage,
  navigatorLike: navigator,
});
setCurrentLocale(locale);
document.documentElement.lang = locale;

const sessionLifecycle = createSessionLifecycle({
  relayBaseUrl,
  relayOrigin,
  webOrigin,
  storage: localStorage,
});
registerLocalDraft(sessionLifecycle,relayBaseUrl);
const forumDataAdapter = createForumDataAdapter({
  relayBaseUrl,
  storage: localStorage,
});
function consumePublicHome() {
  const data = document.getElementById('elix-home-data');
  if (!data) return;
  data.remove();
  if (location.hash && location.hash !== '#/') return;
  try { return JSON.parse(data.textContent); } catch { return undefined; }
}
const pageController = createPageController({
  initialPublicFeed: consumePublicHome(),
  initialSessionLookup: relayBaseUrl === window.location.origin && window.location.pathname === '/'
    ? globalThis.__ELIX_RUNTIME_CONFIG__?.initialSessionLookup : undefined,
  sessionLifecycle,
  forumDataAdapter,
  historyLike: window.history,
});

createForumUiApp({
  root,
  oauthVerification: createOAuthVerificationFlow({ apiBaseUrl: relayBaseUrl }),
  integrityProvider: createRecaptchaIntegrityProvider({
    siteKey: recaptchaSiteKey,
  }),
  pageController,
  sessionLifecycle,
  forumDataAdapter,
  storage: localStorage,
  windowLike: window,
  notificationPollIntervalMs,
}).start().catch(() => {
  // The app renders a retryable error; keep startup rejection handled.
  console.error('Elix could not load the current page.');
});

const discussionPilots = globalThis.__ELIX_RUNTIME_CONFIG__?.discussionPilots === true;
let directory;
async function pilotBoards() {
  if (!directory || directory.until < Date.now()) {
    const request = fetch('/api/v3/discussion-pilots', {credentials:'omit',cache:'no-store'})
      .then(r => r.ok ? r.json() : null)
      .then(data => Array.isArray(data?.boards) ? data.boards : [])
      .catch(() => []);
    directory = {until: Date.now()+30000,request};
  }
  return directory.request;
}
if (discussionPilots && globalThis.customElements && !customElements.get('elix-companions')) {
  registerCompanions(sessionLifecycle, pilotBoards);
}
if (discussionPilots && globalThis.customElements && !customElements.get('elix-taste')) {
  registerTaste(sessionLifecycle, async id => (await pilotBoards()).find(
    board => board.taste === true && [board.id,board.board_id].includes(id)));
}

// Coalesce only the short-lived public read; never block the home feed on it.
// Cache the public directory for selection against the exact visible highlights.
let featuredRequest;
async function readFeaturedDirectory() {
  if (!featuredRequest || featuredRequest.until < Date.now()) {
    featuredRequest = {
      until: Date.now() + 15000,
      request: fetch('/api/v3/deliberations/featured', {credentials:'omit',cache:'no-store',signal:AbortSignal.timeout(5000)})
        .then(r => r.ok ? r.json() : null)
        .catch(() => null),
    };
  }
  return featuredRequest.request;
}
if (discussionPilots && globalThis.customElements && !customElements.get('elix-consensus')) {
  registerHighlights(locale.startsWith('zh'));
  customElements.define('elix-consensus', class extends HTMLElement {
    async connectedCallback() {
      this.replaceChildren();
      const key=this.getAttribute('board');
      const boards = await pilotBoards();
      const board=boards.find(b=>b.consensus === true && (!key || [b.id,b.board_id].includes(key)));
      if (!this.isConnected || (!board && !this.hasAttribute('featured'))) return;
      if (this.hasAttribute('featured')) {
        const previous = this.previousElementSibling;
        const highlights = previous?.matches('elix-deliberations:not([nav])') ? previous : null;
        const allowed = new Set(boards.filter(b => b.consensus === true).map(b => b.id));
        const topic = await featuredAfterHighlights(readFeaturedDirectory(), allowed, highlights);
        if (!this.isConnected || !topic) return;
        const zh = locale.startsWith('zh');
        const card = document.createElement('article');
        card.className = 'card featured-consensus-card';
        const label = document.createElement('small');
        label.textContent = topic?.count != null
          ? (zh ? '精選話題 · 依公開的已驗證參與者人數' : 'Popular deliberation · based on the published number of verified participants')
          : (zh ? '近期話題' : 'Recent deliberation');
        card.append(label);
        if (topic) {
          const link = document.createElement('a');
          link.href = (topic.board === 'elix:public' ? '/deliberations/' :
            '/boards/' + encodeURIComponent(topic.board) + '/deliberations/') + encodeURIComponent(topic.id);
          link.textContent = topic.title;
          link.className = 'featured-consensus-title';
          const prompt = document.createElement('p');
          prompt.textContent = topic.prompt;
          const cta = document.createElement('a');
          cta.href = link.href;
          cta.textContent = zh ? '逐題回答或看討論 →' : 'Answer one at a time or read the discussion →';
          const owner = document.createElement('small');
          owner.textContent = topic.scope === 'public'
            ? (zh ? '大家怎麼看' : 'Public deliberation')
            : topic.boardTitle;
          if (owner.textContent) card.append(owner);
          card.append(link, prompt, cta);
        }
        const more = document.createElement('a');
        more.href = '/deliberations';
        more.textContent = zh ? '全部話題 →' : 'All deliberations →';
        more.className = 'featured-consensus-more';
        card.append(more);
        this.replaceChildren(card);
        return;
      }
      const id=key ? board.id : null;
      const link=document.createElement('a');
      link.href=id?'/boards/'+encodeURIComponent(id)+'/deliberations':'/deliberations';
      if(this.hasAttribute('thread'))link.href+='?source='+encodeURIComponent(this.getAttribute('thread'));
      const thread = this.hasAttribute('thread');
      link.textContent=locale.startsWith('zh')?(thread?'關聯或發起話題 →':'看板話題 →'):(thread?'Link or start deliberation →':'Board deliberations →');
      // Existing legacy topics remain reachable, but don't offer two competing
      // creation controls on boards with the canonical V3 feature enabled.
      if (!thread && key) {
        const legacy = this.closest('.board-detail')?.querySelector('.deliberation-list');
        if (legacy) {
          legacy.querySelector('[data-action="new-deliberation"]')?.remove();
          if (!legacy.classList.contains('is-populated')) legacy.hidden = true;
          else legacy.querySelector('h3').textContent = locale.startsWith('zh')?'舊版話題':'Legacy deliberations';
        }
      }
      this.replaceChildren(link);
    }
  });
}

// Old hash links may also identify a V3 topic. Keep v1 IDs on their original route.
async function followConsensusLink(){
 const hash=location.hash;
 const match=/^#(\/boards\/[a-z0-9_-]+\/deliberations\/[a-f0-9-]{36})$/i.exec(hash);
 if(!match)return;
 try {
  const r=await fetch('/api/v3'+match[1]+'/legacy',{credentials:'omit',cache:'no-store'});
  if(r.ok&&(await r.json()).code==='upgrade_required'&&location.hash===hash)location.replace(match[1]);
 }catch{/* The existing route can still display its normal retry state. */}
}
if(discussionPilots && globalThis.addEventListener){
 globalThis.addEventListener('hashchange',followConsensusLink);
 void followConsensusLink();
}
