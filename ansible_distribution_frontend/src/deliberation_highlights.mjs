import { displayTime, esc } from './consensus_view.mjs';
import { icon } from './icons.mjs';

const topicId = /^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/;

// Preserve the newest lead, reserve the remaining slots for ranked popular
// topics, then fill the latest list with its other not-yet-displayed entries.
export function selectHighlights(data) {
  const seen = new Set();
  function take(raw, limit) {
    const selected = [];
    for (const t of Array.isArray(raw) ? raw : []) {
      if (selected.length >= limit) break;
      if (typeof t?.id !== 'string' || !topicId.test(t.id) ||
          typeof t.title !== 'string' || !t.title.trim() || seen.has(t.id)) continue;
      seen.add(t.id);
      selected.push(t);
    }
    return selected;
  }
  if (data?.enabled !== true || !Array.isArray(data.latest) || !Array.isArray(data.hot))
    return {latest: [], hot: [], ids: seen};
  const lead = take(data.latest, 1);
  const hot = take(data.hot, 5);
  const latest = [...lead, ...take(data.latest, 5 - lead.length)];
  return {latest, hot, ids: seen};
}

export function highlightsHtml(data, zh) {
  if (data?.enabled === false) return '';
  const title = zh ? '大家怎麼看' : 'What do you think?';
  const header = `<header><h2>${title}</h2><a href="/deliberations">${zh ? '查看全部' : 'View all'} →</a></header>`;
  if (!data?.enabled || !Array.isArray(data.latest) || !Array.isArray(data.hot))
    return header + `<small>${zh ? '暫時無法載入話題' : 'Topics unavailable'}</small>`;
  function list(name, topics, latest = false) {
    const rows = topics.map((t,index) => {
        const lead = latest && index === 0;
        const prompt = lead && typeof t.prompt === 'string' ? esc(t.prompt) : '';
        const close = lead && t.closes_at ? (zh ? '截止 ' + displayTime(t.closes_at) :
          'Closes ' + esc(t.closes_at)) : '';
        return `<li data-topic-id="${t.id}"${lead ? ' class="lead-topic"' : ''}><a href="/deliberations/${t.id}">
          <span>${esc(t.title)}</span>${lead ? `<p>${prompt}</p><small>${close}</small><strong>${zh?'看看話題':'Read topic'} →</strong>` : ''}
        </a></li>`;
      }).join('');
    return rows ? `<section><h3>${name}</h3><ol>${rows}</ol></section>` : '';
  }
  const {latest, hot} = selectHighlights(data);
  if (!latest.length && !hot.length)
    return header + '<small>' + (zh ? '目前沒有進行中的話題' : 'No open topics') + '</small>';
  return header + '<div>' + list(zh ? '最新話題' : 'Latest', latest, true) +
    list(zh ? '熱門話題' : 'Popular', hot) + '</div>' + (hot.length ? '<small>' +
    (zh ? '熱門按近 7 天公開回覆人數排序，同分時新題優先；同一話題只顯示一次。' :
      'Popular by distinct public repliers over 7 days, newest first on ties; each topic is shown once.') + '</small>' : '');
}

export function registerHighlights(zh) {
  let pending;
  // Keep the server-rendered question visible when the SPA replaces the home shell.
  const seed = document.querySelector('elix-deliberations .lead-topic')?.closest('elix-deliberations');
  const initial = seed?.cloneNode(true);
  const expires = Date.now() + 5000;
  customElements.define('elix-deliberations', class extends HTMLElement {
    connectedCallback() {
      // The adjacent featured card waits for the exact rendered selection,
      // including a server-rendered seed, before choosing another topic.
      this.ready = this.renderTopics();
    }
    async renderTopics() {
      if (this.hasAttribute('nav')) {
        const label = zh ? '大家怎麼看' : 'What do you think?';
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
