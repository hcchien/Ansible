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
export const base = (b) => '/boards/' + encodeURIComponent(b) + '/deliberations';
export const labels = {
  cross_group_agree: '共同認同',
  cross_group_disagree: '共同反對',
  polarized: '跨立場歧異',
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
const stages = { collecting: '收集中', frozen: '已凍結', published: '已結案', archived: '已歸檔' };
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
    role +
    ' 可發起 · 最低 ' +
    esc(r?.min_participants ?? 30) +
    ' 人，兩方各 ' +
    esc(r?.min_group ?? 10) +
    ' 人。' +
    esc((r?.attributes ?? []).join('、'))
  );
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
      ${r.viewpoint ? '<p><strong>報導觀點（發起者整理）</strong>：' + esc(r.viewpoint) + '</p>' : '<p>尚未提供報導觀點</p>'}</li>`];
  });
  return entries.length ? '<section class="reference-links" aria-label="參考報導"><h2>參考報導</h2><ul>' +
    entries.join('') + '</ul></section>' : '';
}
export function summary(t) {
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
    ? '這份報告的高信任性意見僅納入作答與統計時均具有效 Lv.2 資格的帳號。'
    : '高信任性意見納入作答與統計時均具有效 Lv.2 資格，或已同意且兩個時間點均有有效社群見證的帳號。';
  const sample = v ? '高信任性意見' : '全體意見';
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
  return `<header><span class="tag">${stages[t.status]} · Lv.${esc(t.min_post_tier)} 可參與</span><h1>${esc(t.title)}</h1>
 <p>${esc(t.prompt)}</p>${referenceLinks(t)}${relatedThreads(t)}<small>權限歸屬：${t.scope === "public" ? "公共審議" : esc(t.board_title ?? t.board)}<br>由 ${esc(t.host)} 發起<br>截止 ${displayTime(t.closes_at)}</small>
 ${t.status === 'collecting' ? '<section class="participation-entry"><button data-act="start">回答幾題</button><p>一次回答一個觀點，題目由系統公平派發。可以同意、不同意或跳過，也可以只看討論。</p></section>' : ''}
 <nav aria-label="比較參與帳號"><a aria-current="${v}" href="${path}">高信任性意見</a><a aria-current="${!v}" href="${path}?cohort=all_accounts">全體意見</a></nav>
 <p role="status">${v && r.status === 'insufficient' ? '高信任性意見樣本不足 · ' : ''}${status[r.status]} · ${sample}${shown.participant_count ? ' ' + shown.participant_count + ' 個帳號' : ''}</p>
 <small>${shown !== r ? '上次安全結果' : '統計時間'} ${displayTime(shown.as_of)} · 方法 v${esc(shown.algorithm_version)}${shown.reason_codes.includes('pending_changes') ? ' · 未含最後一批變動' : ''}</small>
 <div class="pair"><section><b>交集</b>${example((i) => i.classification.startsWith('cross_group'), '目前沒有符合條件的共識')}</section>
 <section><b>歧異</b>${example((i) => i.classification === 'polarized', '目前沒有符合條件的歧異')}</section></div>
 <button class="light" data-act="share">複製公開連結</button>
 <details><summary>背景與計算方式</summary><p>${rules(t)}</p><p>${esc(t.context)}</p>
 <p>立場題「${esc(t.statements.find((s) => s.kind === 'anchor')?.text ?? '已撤回')}」同意者為甲，不同意者為乙。未答或跳過者只計整體。兩樣本重疊，不能相加。每個帳號每句只算一次，不加權。${qualification}這反映參與來源的驗證，不代表意見較正確或較具代表性。同意率排除跳過。統計每 15 分鐘更新，可能因隱私門檻隱藏。</p></details></header>
 <aside>結果來自主動參與這場討論的帳號。驗證可減少重複參與，無法排除集體動員。結果不代表全體民意。</aside>`;
}
export function results(t, mine = {}) {
  const r = t.report.status === 'under_review' && t.last_safe ? t.last_safe : t.report;
  const groups = [
    ['跨立場共識', 'cross_group_agree', 'cross_group_disagree'],
    ['歧異', 'polarized', 'overall_split'],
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
       ? `<p>整體同意率 ${num(i.agree, e)}（${i.agree}/${e}） · 跳過 ${i.pass}</p>
   ${i.classification.startsWith('cross_group') || i.classification === 'polarized' ? i.groups.map((g, n) => `<span class="tag">${n ? '乙' : '甲'} ${num(g.agree, g.decisive)}（${g.agree}/${g.decisive}）</span>`).join(' ') : ''}
   ${i.different ? '<p>兩組樣本結果不同，相差至少 15 個百分點。高信任性及全體有效回答數 ' + esc((i.denominators ?? []).join(' / ')) + '。</p>' : ''}${i.reason_codes.length ? '<p>跨立場比較未涵蓋所有人。</p>' : ''}`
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
        '<h2>' +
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
export function directory(data, board, source) {
  const sourceBoard = source && data.boards.find(b => b.id === board) ? board : null;
  const boards = data.boards.filter(b => sourceBoard || !board || b.id === board);
  const row = (b, t) => {
    const linked = sourceBoard && isRelated(t, sourceBoard, source);
    const path = base(b.id) + '/' + encodeURIComponent(t.id);
    const action = sourceBoard ? '<button class="light" data-act="relation" data-id="' +
      esc(path) + '" data-method="' + (linked ? 'DELETE' : 'POST') + '">' +
      (linked ? '取消關聯' : '關聯此審議') + '</button>' : '';
    return '<article><a href="' + esc(path) + '"><h3>' + esc(t.title) + '</h3>' +
      esc(t.prompt) + '</a><p>' + esc(b.title) + ' · ' + stages[t.status] + ' · ' +
      status[t.report.status] + (linked ? ' · 已關聯' : '') + '</p>' + action + '</article>';
  };
  const related = sourceBoard ? boards.flatMap(b => b.topics
    .filter(t => isRelated(t, sourceBoard, source)).map(t => row(b, t))) : [];
  return '<h1>' + (sourceBoard ? '此討論的審議' : board ? '看板審議' : '審議探索') + '</h1>' +
    (sourceBoard ? '<p>討論作者或板務可關聯既有審議，也可以在原看板發起新審議。關聯不會變更審議的權限。</p>' +
      '<section><h2>已關聯的審議</h2>' + (related.join('') || '<p>尚無關聯</p>') + '</section>' : '') +
    (boards.map(b => {
      const label = b.scope === 'public' ? '公共審議' : b.title;
      const create = !sourceBoard || sourceBoard === b.id
        ? '<a class="button" href="' + base(b.id) + '?create=1' +
          (sourceBoard ? '&amp;source=' + encodeURIComponent(source) : '') + '">' +
          (sourceBoard ? '由此討論發起審議' : '發起審議') + '</a>' : '';
      const topics = b.topics.filter(t => !sourceBoard || !isRelated(t, sourceBoard, source));
      return '<section><h2>' + esc(label) + '</h2><small class="board-rules" data-board="' +
        esc(b.id) + '">' + rules(b) + '</small>' + create +
        (topics.map(t => row(b,t)).join('') || '<p>目前沒有其他議題</p>') + '</section>';
    }).join('') || '<p>目前沒有開放的試辦看板。</p>');
}
export async function renderConsensus(url, origin) {
  const match = /^\/boards\/([A-Za-z0-9_-]+)\/deliberations(?:\/([a-f0-9-]{36}))?$/.exec(
    url.pathname,
  );
  if (!match && url.pathname !== '/deliberations' && url.pathname !== '/deliberations/login')
    return null;
  const login = url.pathname.endsWith('/login');
  let body = '',
    title = '共識與歧異',
    code = 200;
  if (login)
    body =
      '<h1>登入 Elix</h1><p>使用 Passkey 登入託管帳號。Google reCAPTCHA 將處理安全訊號以保護登入。</p><button data-act="login">以 Passkey 登入</button>';
  else
    try {
      const path = match?.[2]
        ? '/api/v3' +
          url.pathname +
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
      if (match?.[2]) {
        title = data.title;
        body = summary(data) + '<div id="results">' + results(data) + '</div>';
      } else body = directory(data, match?.[1], url.searchParams.has("create") ? null : url.searchParams.get("source"));
    } catch {
      if (code === 200) code = 503;
      body = '<h1>議題暫不可用</h1><a href="/deliberations">回到議題列表</a>';
    }
  return {
    code,
    html: `<!doctype html><html lang="zh-Hant"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>${esc(title)} · Elix</title><link rel="stylesheet" href="/src/consensus.css"><script src="/runtime-config.js"></script><script type="module" src="/src/consensus_client.mjs"></script></head><body><main><nav aria-label="主要導覽"><a href="/">Elix</a><a href="/deliberations">審議探索</a></nav><div id="notice" role="status"></div><div id="reader">${body}</div><div id="work"></div></main></body></html>`,
  };
}
