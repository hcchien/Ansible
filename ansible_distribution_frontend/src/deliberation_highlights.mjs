import { displayTime, esc } from './consensus_view.mjs';
import { icon } from './icons.mjs';

const topicId = /^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/;

export function highlightsHtml(data, zh) {
  if (data?.enabled === false) return '';
  const title = zh ? '公共審議' : 'Public deliberation';
  const header = `<header><h2>${title}</h2><a href="/deliberations">${zh ? '查看全部' : 'View all'} →</a></header>`;
  if (!data?.enabled || !Array.isArray(data.latest) || !Array.isArray(data.hot))
    return header + `<small>${zh ? '暫時無法載入審議' : 'Deliberations unavailable'}</small>`;
  function list(name, topics, latest = false) {
    const rows = topics.filter(t => typeof t?.id === 'string' && topicId.test(t.id) && typeof t.title === 'string' && t.title.trim())
      .slice(0, 5).map((t,index) => {
        const lead = latest && index === 0;
        const prompt = lead && typeof t.prompt === 'string' ? esc(t.prompt) : '';
        const close = lead && t.closes_at ? (zh ? '截止 ' + displayTime(t.closes_at) :
          'Closes ' + esc(t.closes_at)) : '';
        return `<li${lead ? ' class="lead-topic"' : ''}><a href="/deliberations/${t.id}">
          <span>${esc(t.title)}</span>${lead ? `<p>${prompt}</p><small>${close}</small><strong>${zh?'閱讀議題':'Read topic'} →</strong>` : ''}
        </a></li>`;
      }).join('');
    return `<section><h3>${name}</h3>${rows ? '<ol>' + rows + '</ol>' :
      '<small>' + (zh ? '目前沒有進行中的審議' : 'No open topics') + '</small>'}</section>`;
  }
  return header + '<div>' + list(zh ? '最新審議' : 'Latest', data.latest, true) +
    list(zh ? '熱門審議' : 'Popular', data.hot) + '</div><small>' +
    (zh ? '熱門按近 7 天公開回覆人數排序，同分時新題優先。' :
      'Popular by distinct public repliers over 7 days, newest first on ties.') + '</small>';
}

export function registerHighlights(zh) {
  let pending;
  // Keep the server-rendered question visible when the SPA replaces the home shell.
  const seed = document.querySelector('elix-deliberations .lead-topic')?.closest('elix-deliberations');
  const initial = seed?.cloneNode(true);
  const expires = Date.now() + 5000;
  customElements.define('elix-deliberations', class extends HTMLElement {
    async connectedCallback() {
      if (this.hasAttribute('nav')) {
        const label = zh ? '公共審議' : 'Public deliberation';
        this.innerHTML = `<a class="rail-item" href="/deliberations" aria-label="${label}">${icon('comment',22,'rail-icon')}<span>${label}</span></a>`;
        return;
      }
      if (initial && Date.now() < expires) {
        if (!this.children.length) this.replaceChildren(...initial.cloneNode(true).childNodes);
        return;
      }
      // Share an in-flight GET across shell renders, without persisting closed topics.
      pending ??= fetch('/api/v3/deliberations/highlights', {
        credentials: 'omit', cache: 'no-store', signal: AbortSignal.timeout(5000),
      }).then(r => r.ok ? r.json() : null).catch(() => null).finally(() => { pending = null; });
      const data = await pending;
      if (this.isConnected) this.innerHTML = highlightsHtml(data, zh);
    }
  });
}
