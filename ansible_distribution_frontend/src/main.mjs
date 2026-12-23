import { registerHighlights } from './deliberation_highlights.mjs';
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

if (discussionPilots && globalThis.customElements && !customElements.get('elix-consensus')) {
  registerHighlights(locale.startsWith('zh'));
  customElements.define('elix-consensus', class extends HTMLElement {
    async connectedCallback() {
      this.replaceChildren();
      const key=this.getAttribute('board');
      const board=key && (await pilotBoards()).find(b=>b.consensus === true && [b.id,b.board_id].includes(key));
      if (!this.isConnected || (key && !board)) return;
      const id=key ? board.id : null;
      const link=document.createElement('a');
      link.href=id?'/boards/'+encodeURIComponent(id)+'/deliberations':'/deliberations';
      if(this.hasAttribute('thread'))link.href+='?source='+encodeURIComponent(this.getAttribute('thread'));
      link.textContent=locale.startsWith('zh')?'公共審議 →':'Public deliberation →';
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
