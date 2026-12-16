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
const forumDataAdapter = createForumDataAdapter({
  relayBaseUrl,
  storage: localStorage,
});
const pageController = createPageController({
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
if (discussionPilots && globalThis.customElements && !customElements.get('elix-taste')) registerTaste(sessionLifecycle);

// Only render the pilot entry for explicitly enabled public boards.
if (discussionPilots && globalThis.customElements && !customElements.get('elix-consensus')) {
  let directory;
  customElements.define('elix-consensus', class extends HTMLElement {
    async connectedCallback() {
      directory ??= fetch('/api/v3/deliberations', {credentials:'omit',cache:'no-store'})
        .then(r=>r.ok?r.json():null).catch(()=>null);
      const boards=(await directory)?.boards;
      const id=this.getAttribute('board');
      if (!boards?.some(b=>!id||b.id===id)) return;
      const link=document.createElement('a');
      link.href=id?'/boards/'+encodeURIComponent(id)+'/deliberations':'/deliberations';
      if(this.hasAttribute('thread'))link.href+='?source='+encodeURIComponent(this.getAttribute('thread'));
      link.textContent=locale.startsWith('zh')?'共識與歧異 →':'Consensus and differences →';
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
