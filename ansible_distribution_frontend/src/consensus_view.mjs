import { hasReports, compareMode, compareSummary, compareResults, compareTopicInfo, listSampleStatus } from './consensus_compare.mjs';
export const esc = (x) =>
  String(x ?? '').replace(
    /[&<>"']/g,
    (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c],
  );
export function displayTime(value) {
  if (value == null || value === '') return '尚未提供';
  const date = new Date(typeof value === 'number' ? value * 1000 : value);
  if (!Number.isFinite(date.getTime())) return '尚未提供';
  const taipei = new Date(date.getTime() + 8 * 60 * 60 * 1000);
  return taipei.toISOString().slice(0, 16).replaceAll('-', '/').replace('T', ' ') + '（台北時間）';
}
export const base = (b) => b==='elix:public' ? '/deliberations' : '/boards/' + encodeURIComponent(b) + '/deliberations';
export const labels = {
  cross_group_agree: '共同認同',
  cross_group_disagree: '共同反對',
  polarized: '兩邊看法不同',
  overall_split: '整體接近各半',
  other: '其他觀點',
  insufficient: '仍需更多回應',
};
const status = {
  ready: '階段結果',
  insufficient: '回應不足或未達公開門檻',
  under_review: '短時間參與增加，結果複核中',
  recomputing: '資料變動，重新統計中',
  unavailable: '統計暫不可用',
};
const stages = { collecting: '開放回應', frozen: '已凍結', published: '已結案', archived: '已歸檔' };
const num = (a, e) => (e ? Math.round((100 * a) / e) + '%' : '—');
const score = (i) => {
  const q = i.agree / (i.agree + i.disagree);
  const [a, b] = (i.groups || []).map((g) => g.agree / g.decisive);
  return (
    {
      cross_group_agree: Math.min(a, b),
      cross_group_disagree: 1 - Math.max(a, b),
      polarized: Math.abs(a - b),
      overall_split: -Math.abs(0.5 - q),
    }[i.classification] ?? 0
  );
};
export function rules(t) {
  const r = t.rules;
  const role =
    { posters: '可發文者', moderators: '板主', owners: '看板擁有者' }[r?.creation] || '可發文者';
  return (
    'Lv.' +
    esc(t.min_post_tier) +
    ' 可參與 · ' +
    (t.board === 'elix:public' || t.standalone ? '指定主持人' : role) +
    ' 可發起 · 最低 ' +
    esc(r?.min_participants ?? 30) +
    ' 人，兩方各 ' +
    esc(r?.min_group ?? 10) +
    ' 人。' +
    esc((r?.attributes ?? []).join('、'))
  );
}
function sources(t) {
  return t.source_urls.map((url, index) => {
    let host;
    try {
      const target = new URL(url);
      if (target.protocol !== 'https:') return '';
      host = target.hostname;
    } catch { return ''; }
    return `<a class="source-link" rel="noreferrer" href="${esc(url)}">${index + 1}. ${esc(host)}</a>`;
  }).join('');
}

export function topicInfo(t, locale = 'zh') {
  if (hasReports(t)) return topicInfoShell(t, compareTopicInfo(t, locale));
  const report = t.report.status === 'under_review' && t.last_safe ? t.last_safe : t.report;
  return `<div class="side-panel"><h2>話題資訊</h2>
    <strong>${stages[t.status]}</strong><p>截止 ${displayTime(t.closes_at)}</p>
    <div class="sample-status"><p>${t.report.cohort === 'verified_human' ? '已驗證參與者' : '全體意見'} · ${status[t.report.status]}</p>
    ${report.participant_count == null ? '' : `<p>${report !== t.report ? '上次安全結果 · ' : ''}${esc(report.participant_count)} 個帳號</p>`}
    </div>
    ${t.source_urls.length && !t.source_references?.length ? '<h2>新聞來源</h2>' + sources(t) : ''}</div>`;
}
function topicInfoShell(t, statusHtml) {
  return `<div class="side-panel"><h2>話題資訊</h2>
    <strong>${stages[t.status]}</strong><p>截止 ${displayTime(t.closes_at)}</p>
    ${statusHtml}
    ${t.source_urls.length && !t.source_references?.length ? '<h2>新聞來源</h2>' + sources(t) : ''}</div>`;
}


// Render the existing URLs, enriched only by matching reviewed metadata.
export function referenceLinks(t) {
  const urls = Array.isArray(t.source_urls) ? t.source_urls : [];
  const refs = Array.isArray(t.source_references) ? t.source_references : [];
  const entries = [...new Set(urls)].flatMap(raw => {
    if (typeof raw !== 'string') return [];
    let u;
    try { u = new URL(raw); } catch { return []; }
    if (u.protocol !== 'https:' || u.username || u.password || !u.hostname) return [];
    const r = refs.find(v => v?.url === raw) ?? {};
    const heading = r.title || u.hostname;
    return [`<li><a href="${esc(u.href)}" target="_blank" rel="noopener noreferrer">${esc(heading)}</a>
      <small>${esc(r.publisher && r.publisher !== u.hostname ? r.publisher + ' · ' + u.hostname : u.hostname)}</small>
      ${r.viewpoint ? '<p><strong>報導焦點</strong>：' + esc(r.viewpoint) + '</p>' : '<p>尚未提供報導焦點</p>'}</li>`];
  });
  return entries.length ? '<details open class="reference-links" aria-label="參考報導"><summary>參考報導（' + entries.length + ' 篇）</summary><ul>' +
    entries.join('') + '</ul></details>' : '';
}
// Each page retains the server's coverage and author ordering.
export function nextCards(statements, viewer, seen, first) {
  const used = new Set([...viewer.answered, ...seen]);
  const active = new Set(statements.filter(s => s.kind === 'ordinary').map(s => s.id));
  const ids = [...new Set(viewer.queue)].filter(id => active.has(id) && !used.has(id));
  const anchor = statements.find(s => s.kind === 'anchor' && !used.has(s.id));
  if (first && anchor) {
    const slots = Math.min(ids.length + 1, 3);
    const slot = viewer.anchor_slot ?? Math.floor(Math.random() * slots);
    ids.splice(Math.min(slot, slots - 1), 0, anchor.id);
  }
  return ids;
}

export function entryCards(topic, viewer, guest, completed = []) {
  if (topic.status !== 'collecting' || viewer?.queue_unavailable) return [];
  if (viewer) return nextCards(topic.statements, viewer, completed, true);
  if (!guest) return [];
  const preview = topic.statements.find(s => s.kind === 'ordinary') ??
    topic.statements.find(s => s.kind === 'anchor');
  return preview ? [preview.id] : [];
}

// This setting belongs to the current topic visit. Never serialize it in SSR.
export function topicConsent(t, accepted, witnessConsent) {
  return `<details id="topic-consent" ${accepted ? '' : 'open'}>
    <summary>這個話題的作答設定</summary>
    <p>主機知道參與帳號，選項在裝置加密，僅供統計彙總。小樣本仍有推論風險。截止後 90 天內可撤回，期滿銷毀個別回應。</p>
    <label><input type="checkbox" id="answer-consent" ${accepted ? 'checked' : ''}> 我了解並同意上述作答方式</label>
    ${t.witness_available === true ? '<label><input type="checkbox" id="witness-consent" ' + (witnessConsent ? 'checked' : '') + '> （選填）若我有有效社群見證，同意將本話題的回答納入「已驗證參與者」的匿名彙總。</label>' : ''}
    <small>設定適用於這次在本話題送出的回答與改答，不影響先前的回答。</small>
  </details>`;
}

export function summary(t, complete = false, options = {}) {
  const r = t.report,
    v = r.cohort === 'verified_human',
    path = base(t.board) + '/' + encodeURIComponent(t.id);
  const shown = r.status === 'under_review' && t.last_safe ? t.last_safe : r;
  const items = shown.items
    .filter((i) => i.classification)
    .sort(
      (a, b) =>
        score(b) - score(a) ||
        b.agree + b.disagree - (a.agree + a.disagree) ||
        a.statement_id.localeCompare(b.statement_id),
    );
  const text = (i) => esc(t.statements.find((s) => s.id === i.statement_id)?.text);
  const qualification = shown.algorithm_version === '1.0'
    ? '這份報告的已驗證參與者只包含作答和統計時都具有效 Lv.2 的帳號。'
    : '這組包含具有效 Lv.2 證件驗證的帳號，也包括具有效社群見證、且同意納入統計的 Lv.0 和 Lv.1 帳號。這些資格在作答和統計時都必須有效。具有社群見證不會改變帳號等級，也不會改變該場審議的回答條件。這不代表這些意見較正確或較具代表性。';
  const sample = v ? '已驗證參與者' : '全體意見';
  const example = (test, empty) => {
    const i = items.find(test);
    return i
      ? '<a href="#s-' +
          esc(i.statement_id) +
          '"><strong>' +
          labels[i.classification] +
          '</strong>　' +
          text(i) +
          '</a>'
      : empty;
  };
  const open = t.status === 'collecting';
  const help = complete && open ? '目前的觀點都看完了。可以提出新觀點，或查看結果與討論。' : open ? '正在載入待答觀點…' : '這題已停止收件，仍可閱讀觀點和討論。';
  return `<header class="topic-intro"><div class="meta"><span class="tag">${stages[t.status]} · Lv.${esc(t.min_post_tier)} 可參與</span><small>截止 ${displayTime(t.closes_at)}</small></div>
 <h1>${esc(t.title)}</h1><p class="question">${esc(t.prompt)}</p>
 <nav class="topic-modes" aria-label="話題內容">
 ${open ? '<a href="#participate">參與</a>' : ''}<a href="#results">結果</a><a href="#discussion">討論</a></nav>
 <div class="topic-context">
 <div id="participate" class="participate"><div id="current-card"><p role="status">${help}</p>
 ${open && complete ? '<button data-act="start">查看新觀點</button>' : ''}</div>
 <div class="actions">${open ? '<button class="light" data-act="compose">＋ 提出觀點</button>' : ''}<button class="light" data-act="share">複製公開連結</button></div></div>
 ${referenceLinks(t)}${relatedThreads(t)}
 <small>${t.board === 'elix:public' ? '' : '所屬看板 · ' + esc(t.board_title ?? t.board) + '<br>'}${t.ai_assisted ? "AI 協作 · 由 "+esc(t.host)+" 審定發布" : "由 "+esc(t.host)+" 發起"}</small>
 <details><summary>查看背景與計算方式</summary><p>${rules(t)}</p><p>${esc(t.context)}</p>
 <p>立場題同意者為甲，不同意者為乙。未答或跳過者只計整體。兩樣本重疊，不能相加。每個帳號每句只算一次，不加權。${qualification}這反映參與來源的驗證，不代表意見較正確或較具代表性。同意率排除跳過。統計每 15 分鐘更新，可能因隱私門檻隱藏。</p></details></div></header>
 ${outcomeSection(t, options)}
 <aside class="result-note">結果來自主動參與這場討論的帳號。驗證可減少重複參與，無法排除集體動員。結果不代表全體民意。</aside>`;
}
function outcomeSection(t, options = {}) {
  if (hasReports(t)) return compareSummary(t, compareMode(options.cohort), options.locale ?? 'zh');
  const r = t.report,
    v = r.cohort === 'verified_human',
    path = base(t.board) + '/' + encodeURIComponent(t.id);
  const shown = r.status === 'under_review' && t.last_safe ? t.last_safe : r;
  const items = shown.items
    .filter((i) => i.classification)
    .sort(
      (a, b) =>
        score(b) - score(a) ||
        b.agree + b.disagree - (a.agree + a.disagree) ||
        a.statement_id.localeCompare(b.statement_id),
    );
  const text = (i) => esc(t.statements.find((s) => s.id === i.statement_id)?.text);
  const sample = v ? '已驗證參與者' : '全體意見';
  const example = (test, empty) => {
    const i = items.find(test);
    return i
      ? '<a href="#s-' +
          esc(i.statement_id) +
          '"><strong>' +
          labels[i.classification] +
          '</strong>　' +
          text(i) +
          '</a>'
      : empty;
  };
  return `<section class="snapshot" id="outcome" aria-label="回應進度"><h2>目前的回應</h2>
 <nav class="segments" aria-label="比較參與帳號"><a aria-current="${v}" href="${path}#results">已驗證參與者</a><a aria-current="${!v}" href="${path}?cohort=all_accounts">全體意見</a></nav>
 <p role="status">${v && r.status === 'insufficient' ? '已驗證參與者樣本不足 · ' : ''}${status[r.status]} · ${sample}${shown.participant_count ? ' ' + shown.participant_count + ' 個帳號' : ''}</p>
 <small>${shown !== r ? '上次安全結果' : '統計時間'} ${displayTime(shown.as_of)} · 方法 v${esc(shown.algorithm_version)}${shown.reason_codes.includes('pending_changes') ? ' · 未含最後一批變動' : ''}</small>
 ${items.length ? ` <div class="pair"><section class="agreement"><b>不同立場的共識</b>${example((i) => i.classification.startsWith('cross_group'), '目前沒有符合條件的共識')}</section>
 <section class="division"><b>看法最不同</b>${example((i) => i.classification === 'polarized', '還沒有可公開的分歧')}</section></div>
` : r.status === 'insufficient' ? '<p class="waiting">為了保護參與者，達到公開門檻後才會顯示比例。現在可以先閱讀下方觀點。</p>' : ''}
 </section>`;
}
export function voteChoices() {
  const choices = [
    ['同意', 'agree', 'M4 12l5 5L20 6'],
    ['不同意', 'disagree', 'M5 5l14 14M19 5L5 19'],
    ['跳過', 'pass', 'M4 12h15m-6-6 6 6-6 6'],
  ];
  return '<div class="choices">' + choices.map(([label, tone, path], index) =>
    `<button type="button" data-act="vote" data-id="${index}" class="${tone}">
      <svg aria-hidden="true" width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><path d="${path}"/></svg>${label}
    </button>`).join('') + '</div>';
}

export function results(t, mine = {}, options = {}) {
  if (hasReports(t)) return compareResults(t, mine, compareMode(options.cohort), options.locale ?? 'zh');
  const r = t.report.status === 'under_review' && t.last_safe ? t.last_safe : t.report;
  const groups = [
    ['不同立場的共識', 'cross_group_agree', 'cross_group_disagree'],
    ['看法分歧', 'polarized', 'overall_split'],
    ['其他觀點', 'other'],
    ['仍需更多回應', null],
  ];
  const rows = t.statements
    .filter((s) => s.kind === 'ordinary')
    .map((s) => ({
      s,
      i: r.items.find((i) => i.statement_id === s.id) ?? { classification: null },
    }));
  function card({ s, i }) {
    const e = i.agree + i.disagree;
    return `<article id="s-${esc(s.id)}"><b>${labels[i.classification] ?? '尚無可公開分析'}</b><h3>${esc(s.text)}</h3>
   ${
     i.classification
       ? `${e > 0 ? '<progress class="opinion-bar" aria-hidden="true" value="' + Number(i.agree) + '" max="' + Number(e) + '"></progress>' : ''}
   <p class="opinion-key"><span>同意 ${num(i.agree, e)}（${i.agree}/${e}）</span><span>不同意 ${num(i.disagree, e)}（${i.disagree}/${e}）</span><span>跳過 ${i.pass}（不計入比例）</span></p>
   ${i.classification.startsWith('cross_group') || i.classification === 'polarized' ? i.groups.map((g, n) => `<span class="tag">${n ? '乙' : '甲'} ${num(g.agree, g.decisive)}（${g.agree}/${g.decisive}）</span>`).join(' ') : ''}
   ${i.different ? '<p>兩組樣本結果不同，相差至少 15 個百分點。有效回答數：已驗證參與者 ' + esc((i.denominators ?? []).join(' / ')) + '。</p>' : ''}${i.reason_codes.length ? '<p>跨立場比較未涵蓋所有人。</p>' : ''}`
       : ''
   }
   ${mine[s.id] != null ? '<p>我的回應 · ' + ['同意', '不同意', '跳過'][mine[s.id]] + '</p>' : ''}
   ${s.source_thread_id ? '<a href="/#/boards/' + encodeURIComponent(t.board) + '/threads/' + encodeURIComponent(s.source_thread_id) + '">原討論串</a>' : ''}
   <a href="#discussion">討論</a></article>`;
  }
  return groups
    .map(([title, ...kinds]) => {
      const list = rows
        .filter(({ i }) => kinds.includes(i.classification))
        .sort(
          (a, b) =>
            score(b.i) - score(a.i) ||
            b.i.agree + b.i.disagree - (a.i.agree + a.i.disagree) ||
            a.s.id.localeCompare(b.s.id),
        );
      if (!list.length) return '';
      return (
        '<h2 class="' + (kinds.includes('polarized') ? 'division' : kinds.includes('cross_group_agree') ? 'agreement' : '') + '">' +
        title +
        '</h2>' +
        list.slice(0, 3).map(card).join('') +
        (list.length > 3
          ? '<details><summary>查看全部 ' +
            list.length +
            ' 項</summary>' +
            list.slice(3).map(card).join('') +
            '</details>'
          : '')
      );
    })
    .join('');
}
// Directory is a discovery view, not a second authority. Source context is
// explicit; every action keeps the destination's canonical board and topic.
export function isRelated(topic, board, thread) {
  return (topic.related_threads ?? []).some(r => r.board_id === board && r.thread_id === thread);
}
export function relatedThreads(t) {
  const refs = t.related_threads ?? [];
  if (!refs.length) return '';
  return '<section aria-label="關聯討論"><h2>關聯討論</h2><ul>' +
    refs.map(r => '<li><a href="/#/boards/' + encodeURIComponent(r.board_id) +
      '/threads/' + encodeURIComponent(r.thread_id) + '">查看討論串</a></li>').join('') +
    '</ul></section>';
}
function threadDirectory(data, board, source) {
  const sourceBoard = source && data.boards.find(b => b.id === board) ? board : null;
  const boards = data.boards.filter(b => !b.standalone && b.id !== 'elix:public' && (sourceBoard || !board || b.id === board));
  const row = (b, t) => {
    const linked = sourceBoard && isRelated(t, sourceBoard, source);
    const path = base(b.id) + '/' + encodeURIComponent(t.id);
    const action = sourceBoard ? '<button class="light" data-act="relation" data-id="' +
      esc(path) + '" data-method="' + (linked ? 'DELETE' : 'POST') + '">' +
      (linked ? '取消關聯' : '關聯此話題') + '</button>' : '';
    return '<article><a href="' + esc(path) + '"><h3>' + esc(t.title) + '</h3>' +
      esc(t.prompt) + '</a><p>' + esc(b.title) + ' · ' + stages[t.status] + ' · ' +
      status[t.report.status] + (linked ? ' · 已關聯' : '') + '</p>' + action + '</article>';
  };
  const related = sourceBoard ? boards.flatMap(b => b.topics
    .filter(t => isRelated(t, sourceBoard, source)).map(t => row(b, t))) : [];
  return '<h1>' + (sourceBoard ? '此討論的話題' : board ? '看板話題' : '探索話題') + '</h1>' +
    (sourceBoard ? '<p>討論作者或板務可關聯既有話題，也可以在原看板發起新話題。關聯不會變更話題的權限。</p>' +
      '<section><h2>已關聯的話題</h2>' + (related.join('') || '<p>尚無關聯</p>') + '</section>' : '') +
    (boards.map(b => {
      const label = b.scope === 'public' ? '大家怎麼看' : b.title;
      const create = !sourceBoard || sourceBoard === b.id
        ? '<a class="button" href="' + base(b.id) + '?create=1' +
          (sourceBoard ? '&amp;source=' + encodeURIComponent(source) : '') + '">' +
          (sourceBoard ? '由此討論發起話題' : '發起話題') + '</a>' : '';
      const topics = b.topics.filter(t => !sourceBoard || !isRelated(t, sourceBoard, source));
      return '<section><h2>' + esc(label) + '</h2><small class="board-rules" data-board="' +
        esc(b.id) + '">' + rules(b) + '</small>' + create +
        (topics.map(t => row(b,t)).join('') || '<p>目前沒有其他話題</p>') + '</section>';
    }).join('') || '<p>目前沒有開放的試辦看板。</p>');
}
function directoryStatus(t) {
  const dual = listSampleStatus(t);
  if (!dual) return status[t.report.status];
  return [dual.text ?? status[t.report?.status], ...dual.lines].filter(Boolean).map(esc).join(' · ');
}
export function directory(data, board, source) {
  if (source && board && board !== 'elix:public') return threadDirectory(data, board, source);
  const scopes = data.boards.filter(b => !board || b.id === board);
  const card = (b,t) => `<article class="topic-row"><a href="${base(b.id)}/${esc(t.id)}">
    <div class="meta"><span class="tag">${stages[t.status]}</span>${t.closes_at ? '<small>截止 ' + displayTime(t.closes_at) + '</small>' : ''}</div>
    <h3>${esc(t.title)}</h3><p>${esc(t.prompt)}</p>
    <div class="meta"><small>${t.ai_assisted ? 'AI 協作 · ' : ''}${directoryStatus(t)}</small>
    <strong>${t.status === 'collecting' ? '看看話題' : '查看結果'} →</strong></div>
  </a></article>`;
  return `<header class="guide">
    <svg role="presentation" viewBox="0 0 96 76" fill="none"><path d="M6 28Q6 6 35 6T64 28Q64 50 35 50L14 61L18 46Q6 40 6 28Z" fill="#c6eb8a"/><path d="M33 44Q33 23 61 23T90 44Q90 55 80 61L84 72L62 65Q33 65 33 44Z" stroke="#fff" stroke-width="4"/><path d="M45 44H76" stroke="#fff" stroke-width="5" stroke-dasharray="5 8"/></svg>
    <h1>大家怎麼看</h1><p>選個你在意的話題，看看別人的想法。逐句選擇同意、不同意或跳過，再看看彼此有哪些共識。</p></header>` +
    (scopes.map(b => {
      const active = b.topics.filter(t => t.status === 'collecting');
      const past = b.topics.filter(t => t.status !== 'collecting');
      return `<div class="directory">
      <h2>${b.standalone ? '進行中的話題' : esc(b.title)}</h2>
      ${active.map(t => card(b,t)).join('') || '<p>目前沒有進行中的話題。</p>'}
      ${past.length ? '<h2>已截止</h2>' + past.map(t => card(b,t)).join('') : ''}
      <details><summary>誰能參與？結果怎麼算？</summary><small class="board-rules">${rules(b)}</small></details>
      ${b.standalone ? '' : '<a class="button" href="'+base(b.id)+'?create=1">發起話題</a>'}
      ${b.editorial ? '<a class="review-entry" href="'+base(b.id)+(b.standalone?'/review':'?review=1')+'">主持人審核</a>' : ''}
      </div>`;
    }).join('') || '<p>目前沒有開放的話題。</p>');
}
export async function renderConsensus(url, origin, { includeShareData = false } = {}) {
  const locale = url.searchParams.get('lang') === 'en' ? 'en' : 'zh';
  const cohortParam = url.searchParams.get('cohort');
  let mode = 'results';
  const match = /^\/boards\/([A-Za-z0-9_-]+)\/deliberations(?:\/([a-f0-9-]{36}))?$/.exec(
    url.pathname,
  );
  const publicTopic = /^\/deliberations\/([a-f0-9-]{36})$/.exec(url.pathname);
  const review = url.pathname === '/deliberations/review';
  if (!publicTopic && !review && !match && url.pathname !== '/deliberations' && url.pathname !== '/deliberations/login')
    return null;
  const login = url.pathname.endsWith('/login');
  let info = '';
  let shareData = null;
  let body = '',
    title = '大家怎麼看',
    code = 200;
  if (review) {
    title='主持人審核';
    body='<p>正在確認主持人權限…</p>';
  } else if (login)
    body =
      '<h1>登入 Elix</h1><p>使用 Passkey 登入託管帳號。Google reCAPTCHA 將處理安全訊號以保護登入。</p><button data-act="login">以 Passkey 登入</button>';
  else
    try {
      const path = match?.[2] || publicTopic
        ? (publicTopic ? '/api/v3/public-deliberations/'+publicTopic[1] : '/api/v3'+url.pathname) +
          (url.searchParams.get('cohort') === 'all_accounts' ? '?cohort=all_accounts' : '')
        : '/api/v3/deliberations';
      const res = await fetch(new URL(path, origin), {
        signal: AbortSignal.timeout(5000),
        redirect: 'error',
      });
      if (!res.ok) {
        code = res.status;
        throw Error();
      }
      const data = await res.json();
      if (match?.[2] || publicTopic) {
        const requestedId = match?.[2] || publicTopic[1];
        if (includeShareData && data.id === requestedId && !data.deleted && !data.removed &&
            data.status !== 'draft' && (!data.visibility || data.visibility === 'public') &&
            data.is_public !== false &&
            (publicTopic ? data.board === 'elix:public' : data.board === match[1])) {
          shareData = data;
        }
        mode = data.status === 'collecting' && !url.searchParams.has('cohort') ? 'participate' : 'results';
        title = data.title;
        const options = { cohort: cohortParam, locale };
        info = topicInfo(data, locale);
        body = summary(data, false, options) + '<div id="results">' + results(data, {}, options) + '</div>';
      } else {
        body = directory(data, match?.[1], url.searchParams.has('create') ? null : url.searchParams.get('source'));
        info = '<div class="side-panel"><h2>如何參與</h2><ol><li>選擇進行中的話題，閱讀背景與新聞。</li><li>逐句選擇同意、不同意或跳過。</li><li>達到公開門檻後，比較共識與歧異。</li></ol></div>';
      }
    } catch {
      if (code === 200) code = 503;
      body = '<h1>話題暫不可用</h1><a href="/deliberations">回到話題列表</a>';
    }
  const { renderAppShell } = await import('./forum_shell_renderer.mjs');
  const { renderLeftRail } = await import('./forum_page_renderers.mjs');
  const viewModel = { page: { id: 'deliberations' }, navigation: [] };
  const rail = renderLeftRail(viewModel, 'deliberations').replaceAll('href="#/', 'href="/#/');
  const shell = renderAppShell({ viewModel, bodyHtml: `
    <div class="cols deliberation-layout">
      ${rail}
      <div class="delib" data-mode="${mode}">
        <div id="notice" role="status"></div>
        <div id="reader">${body}</div>
        <div id="work"></div>
      </div>
      <aside class="right-rail delib" id="topic-info">${info}</aside>
    </div>` });
  return {
    code,
    ...(shareData && code === 200 ? { shareData } : {}),
    html: `<!doctype html><html lang="zh-Hant"><head><meta charset="utf-8">
      <meta name="viewport" content="width=device-width, initial-scale=1">
      <title>${esc(title)} · Elix</title>
      <link rel="stylesheet" href="/src/styles.css">
      <link rel="stylesheet" href="/src/consensus.css">
      <script src="/runtime-config.js"></script>
      <script type="module" src="/src/consensus_client.mjs"></script>
      </head><body>${shell}</body></html>`,
  };
}
