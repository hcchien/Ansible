import { displayTime, esc, results, summary, topicInfo, voteChoices, nextCards, entryCards, topicConsent, base } from './consensus_view.mjs';
import { hasReports, compareMode, viewpointsPage } from './consensus_compare.mjs';
import { keypair, seal, open } from './consensus_crypto.mjs';
import { loginV3Passkey } from './v3_hosted_auth_client.mjs';
import { createRecaptchaIntegrityProvider } from './v3_client_integrity.mjs';
const $ = (s) => document.querySelector(s);
const work = $('#work'),
  reader = $('#reader'),
  notice = $('#notice');
const url = new URL(location.href),
  parts = url.pathname.split('/');
$('[data-public-search]')?.addEventListener('submit', event => {
  event.preventDefault();
  const query = event.currentTarget.elements.q.value.trim().slice(0, 200);
  location.assign('/#/discover' + (query ? '?q=' + encodeURIComponent(query) : ''));
});
const standalone = parts[1]==='deliberations';
const publicTopic = standalone && /^[a-f0-9-]{36}$/.test(parts[2]);
const path = standalone ? '/api/v3/public-deliberations'+(publicTopic?'/'+parts[2]:'') : '/api/v3' + url.pathname;
const cohort =
  url.searchParams.get('cohort') === 'all_accounts' ? 'all_accounts' : 'verified_human';
// W6: comparison mode lives only for this topic visit (U2 §2.7). Never persisted.
let compareSelection = compareMode(url.searchParams.get('cohort'));
const pageLocale = url.searchParams.get('lang') === 'en' || /^en/i.test(document.documentElement.lang || '') && url.searchParams.get('lang') !== 'zh' ? 'en' : 'zh';
const viewOptions = () => ({ cohort: compareSelection, locale: pageLocale });
// Once the B7 dual reports are present, later reads drop the redundant ?cohort= selector.
const topicSuffix = () => (topic && hasReports(topic) ? '' : '?cohort=' + cohort);
let viewpointsReturn = null;
const source = url.searchParams.get('source') || '';
const uid = () => crypto.randomUUID();
const options = ['同意', '不同意', '跳過'];
const reasons = {
  login_required: '請先登入',
  reauth_required: '請重新驗證同一帳號',
  board_restricted: '權限不足、非討論作者／板務或已被禁言',
  relation_limit: '此話題的關聯數已達上限',
  not_found: '議題或來源討論已不存在或不可公開瀏覽',
  tier_required: '未達看板驗證門檻',
  duplicate_statement: '已有相同觀點，請對原句表態',
  stale_vote_intent: '其他裝置已更新，請重新載入我的回應',
  stale_version: '話題已更新，請重新整理',
  independent_review_required: '需由另一位板主複核',
  deliberation_closed: '已停止收件',
  pilot_paused: '試辦暫停此操作，仍可撤回',
  rate_limited: '操作太頻繁',
  analysis_key_unavailable: '加密服務暫不可用',
  invalid_statement: '請檢查陳述、來源及期限',
  not_settled: '等待統計完成',
};
let topic,
  viewer,
  mine = {},
  busy = false,
  draft,
  queue = [],
  guest = false,
  continuous = false,
  finished = false,
  ahead = null,
  completed = new Set(),
  accepted = false,
  witnessConsent = false,
  pending,
  previous = 0;
const msg = (s) => (notice.textContent = s);
const btn = (act, title, id = '', style = 'light') =>
  `<button type="button" class="${style}" data-act="${act}" data-id="${esc(id)}">${esc(title)}</button>`;
async function api(suffix = '', body, method = body ? 'POST' : 'GET', endpoint = path) {
  const response = await fetch(endpoint + suffix, {
    method,
    cache: 'no-store',
    credentials: 'same-origin',
    headers: { 'Content-Type': 'application/json' },
    body: body ? JSON.stringify(body) : undefined,
  });
  const data = await response.json();
  if (!response.ok) throw data;
  return data;
}
function download(data) {
  const a = document.createElement('a');
  a.href = URL.createObjectURL(
    new Blob([JSON.stringify(data, null, 2)], { type: 'application/json' }),
  );
  a.download = 'elix.json';
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 1000);
}
async function login() {
  const channel = new BroadcastChannel('elix-consensus-login');
  const promise = new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(Error()), 120000);
    channel.onmessage = () => {
      clearTimeout(timer);
      resolve();
    };
  });
  window.open('/deliberations/login', '_blank', 'noopener,noreferrer');
  msg('請在新視窗完成登入，完成後會回到此題。');
  notice.insertAdjacentHTML(
    'beforeend',
    '<a href="/deliberations/login" target="_blank" rel="noopener noreferrer">開啟登入視窗</a>',
  );
  try {
    await promise;
    msg('');
  } finally {
    channel.close();
  }
}
async function identity() {
  try {
    viewer = await api('/viewer', {});
  } catch (e) {
    if (e.code !== 'login_required') throw e;
    accepted = witnessConsent = false;
    $('#topic-consent')?.remove();
    await login();
    viewer = await api('/viewer', {});
  }
  guest = false;
}
function selectMode() {
  const hash = location.hash;
  const mode = hash === '#discussion' ? 'discussion'
    : hash === '#participate' && topic.status === 'collecting' ? 'participate'
    : hash === '#results' || hash === '#viewpoints' || hash.startsWith('#s-') || hash === '#responses' ||
      url.searchParams.has('cohort') || topic.status !== 'collecting' ? 'results' : 'participate';
  if (reader.parentElement.dataset.mode === 'participate' && mode !== 'participate') {
    ahead = null;
    const responses = work.querySelector('.response-tools');
    if (responses) responses.innerHTML = responseTools();
  }
  reader.parentElement.dataset.mode = mode;
  for (const link of reader.querySelectorAll('.topic-modes a'))
    link.setAttribute('aria-current', String(link.hash === '#' + mode));
}

function paint() {
  const expanded = [...reader.querySelectorAll('.topic-intro details:not(#topic-consent)')].map(d => d.open);
  if (location.hash === '#viewpoints' && hasReports(topic)) {
    reader.innerHTML = viewpointsPage(topic, pageLocale);
    $('#topic-info').innerHTML = topicInfo(topic, pageLocale);
    return;
  }
  reader.innerHTML = summary(topic, finished, viewOptions()) + '<div id="results">' + results(topic, mine, viewOptions()) + '</div>';
  $('#topic-info').innerHTML = topicInfo(topic, pageLocale);
  reader.querySelectorAll('.topic-intro details').forEach((d, i) => { if (i < expanded.length) d.open = expanded[i]; });
  if (topic.status !== 'collecting') queue = [];
  if (queue.length) stage(false);
  else if (!finished && topic.status === 'collecting')
    $('#current-card').innerHTML = '<p role="status">' +
      (viewer?.queue_unavailable ? '加密服務暫不可用' : '暫時無法取得待答觀點。') + '</p>' + btn('start', '重新載入觀點');
  selectMode();
}
const date = displayTime;
function discussion() {
  const select = $('#sort')?.value || 'time';
  const replies = topic.replies.filter((r) => select !== 'only' || r.verified);
  if (select === 'first') replies.sort((a, b) => Number(b.verified) - Number(a.verified));
  $('#comments').innerHTML =
    replies
      .map(
        (r) =>
          `<article>${esc(r.handle)} · ${date(r.created)} ${r.verified ? ' · Lv.2 證件驗證' : ''}<p>${esc(topic.statements.find((s) => s.id === r.statement_id)?.text)}</p>${esc(r.text)}</article>`,
      )
      .join('') || '目前沒有回覆';
}
function responseTools() {
  const items = topic.statements;
  const openTopic = topic.status === 'collecting';
  const answered = new Set(viewer?.answered);
  const expanded = $('#responses')?.open || location.hash === '#responses';
  const response = s => `<article><strong>${esc(s.text)}</strong>
    ${mine[s.id] != null ? ' · 我的回應 ' + options[mine[s.id]] : ''}
    <div>${openTopic ? btn('answer', viewer.reconfirm.includes(s.id) ? '重新確認' : '改答', s.id) : ''}
    ${btn('withdraw', '撤回回答', s.id)}</div></article>`;
  return `<details id="responses" ${expanded ? 'open' : ''}><summary>我的回應${viewer ? '（' + answered.size + '）' : ''}</summary>
  ${items.filter(s => answered.has(s.id)).map(response).join('')}
  ${btn('viewer', '重新載入我的進度')} ${btn('mine', '重新驗證並比較')} ${btn('download', '下載本人 JSON')}
 ${topic.export_mode === 'aggregates_only' ? btn('export', '下載安全彙總') : ''}
 <p>${viewer ? viewer.answered.length + ' 項已回答。' : ''}重新驗證會開啟 Passkey 登入視窗。</p>
 ${viewer?.queue_unavailable ? '<p>加密服務暫不可用，仍可撤回。</p>' : ''}
 ${(viewer?.answered || [])
   .filter((id) => !items.some((s) => s.id === id))
   .map((id) => btn('withdraw', '撤回已隱藏項目的回答 · ' + id, id))
   .join('')}
 ${(viewer?.hidden || []).map((s) => '<p>已隱藏 · ' + esc(s.text) + (viewer.own.includes(s.id) ? btn('delete', '撤回陳述', s.id) : '') + '</p>').join('')}
 </details>`;
}
function panel() {
  reader.hidden = false;
  const items = topic.statements;
  const openTopic = topic.status === 'collecting';
  const ids = items
    .filter((s) => s.kind === 'ordinary')
    .map((s) => `<option value="${esc(s.id)}">${esc(s.text)}</option>`)
    .join('');
  const controls = s => `<article id="manage-${esc(s.id)}"><strong>${esc(s.text)}</strong>
    ${s.created > previous && previous ? ' · 新增' : ''}
    <div>${viewer?.own.includes(s.id) ? btn('delete', '撤回陳述', s.id) : ''}
    ${btn('report', '檢舉', s.id)}
    ${viewer?.moderator ? ['remove', 'reject_duplicate', 'mute'].map((a, i) => btn(a, ['移除', '標記重複', '禁言'][i], s.id)).join('') : ''}</div></article>`;
  work.innerHTML = `<div class="response-tools">${responseTools()}</div><div class="discussion-tools">
 ${
   openTopic
     ? `<section><h3>補充觀點</h3>公開假名陳述，主機可辨識作者。<label>一句可獨立判斷的觀點<textarea maxlength="500" id="proposal"></textarea></label>
 <div id="similar"></div>${standalone ? '' : '<label>同板公開討論串 ID（選填）<input id="source" value="'+esc(source)+'"></label>'}${btn('propose', '公開陳述')}</section>`
     : ''
 }
 <h2 id="discussion">討論</h2><label>閱讀順序<select id="sort"><option value="time">最新優先</option><option value="first">強驗證作者優先</option><option value="only">只看強驗證作者</option></select></label><div id="comments"></div>
 ${topic.locked ? '討論已鎖定' : openTopic && ids ? `<label>回應哪一句<select id="target">${ids}</select></label><label>具名公開回覆<textarea id="reply" maxlength="2000"></textarea></label>${btn('reply', '送出回覆')}` : ''}
 <details class="statement-tools"><summary>${viewer?.moderator ? '管理與檢舉觀點' : '檢舉或撤回觀點'}</summary>${items.map(controls).join('')}</details>
 <h2>${standalone ? '主持與公開紀錄' : '板務與公開紀錄'}</h2>
 ${
   viewer?.moderator
     ? `<label>重複項指向<select id="original">${ids}</select></label>${[
         [topic.locked ? 'unlock' : 'lock', topic.locked ? '解除鎖定' : '鎖定討論'],
         ['freeze', '凍結'],
         ['publish', '結案'],
         ['archive', '歸檔'],
         ['review_release', '解除複核'],
       ]
         .map(([a, n]) => btn(a, n, topic.id))
         .join('')}`
     : ''
 }
 ${(viewer?.cases || [])
   .filter((x) => x.status === 'open')
   .map(
     (x) => `<p>${esc(x.action)} · ${esc(x.reason_code)} · ${esc(x.target_id)}
 ${viewer.moderator ? ['dismiss', 'restore', 'remove', 'unmute', 'uphold'].map((a, i) => btn(a, ['駁回', '復原', '移除', '解除禁言', '維持'][i], x.target_id + ':' + x.id)).join('') : ''}</p>`,
   )
   .join('')}
 ${
   topic.audit
     .map(
       (
         e,
       ) => `<article>${date(e.at)} · ${esc(e.action)} · ${esc(e.rule)} · ${esc(e.reason_code)}<br>${esc(e.target_id)} ${esc(e.original_id)}
 ${['remove', 'mute', 'reject_duplicate'].includes(e.action) ? btn('appeal', '申訴', e.target_id) + (viewer?.moderator ? btn(e.action === 'mute' ? 'unmute' : 'restore', '復原', e.target_id) : '') : ''}</article>`,
     )
     .join('') || '尚無公開處置'
 }</div>`;
  discussion();
  $('#sort').onchange = discussion;
  if ($('#proposal'))
    $('#proposal').oninput = (e) => {
      const s = e.target.value.trim();
      $('#similar').innerHTML = s.length
        ? items
            .filter(
              (i) =>
                i.text.includes(s) || s.includes(i.text) || s.slice(0, 5) === i.text.slice(0, 5),
            )
            .map((i) => btn('answer', '相似項 · ' + i.text, i.id))
            .join('')
        : '';
    };
}
// Ask for more while the last card is visible. A speculative read may
// include that card, so always filter it again after the PUT succeeds.
function prefetch() {
  if (continuous && queue.length === 1 && !ahead &&
      topic.statements.some(s => s.kind === 'ordinary' && s.id !== queue[0] &&
        !completed.has(s.id) && !viewer.answered.includes(s.id)))
    ahead = api('/viewer', {}).catch(() => null);
}

async function advance() {
  const sid = queue.shift();
  completed.add(sid);
  if (queue.length) return stage(false, true);
  if (!continuous) {
    history.replaceState(null, '', '#results');
    prepareCards();
    panel();
    paint();
    return msg('已更新回答。');
  }
  const page = await ahead;
  ahead = null;
  try {
    let more = page && !page.queue_unavailable ? nextCards(topic.statements, page, completed, false) : [];
    if (!more.length || page.queue.some(id => !topic.statements.some(s => s.id === id))) {
      const [fresh, state] = await Promise.all([api(topicSuffix()), api('/viewer', {})]);
      if (state.queue_unavailable) throw { code: 'analysis_key_unavailable' };
      topic = fresh;
      viewer = state;
      more = nextCards(topic.statements, state, completed, false);
    } else {
      // The prefetched viewer predates the receipt for the last card.
      page.answered = [...new Set([...page.answered, ...viewer.answered])];
      page.versions[sid] = viewer.versions[sid];
      viewer = page;
    }
    if (more.length && topic.status === 'collecting') {
      queue = more;
      return stage(false, true);
    }
    finished = true;
    history.replaceState(null, '', '#results');
    paint();
    panel();
    msg('目前的觀點都看完了。');
    reader.querySelector('.topic-modes [href="#results"]')?.focus();
  } catch {
    paint();
    panel();
    msg('無法載入下一個觀點。已送出的回答會保留，請稍後繼續。');
    notice.scrollIntoView({block:'center'});
  }
}

function prepareCards() {
  continuous = true;
  ahead = null;
  queue = [];
  finished = false;
  if (topic.status !== 'collecting' || viewer?.queue_unavailable) return;
  queue = entryCards(topic, viewer, guest, completed);
  finished = !!viewer && !queue.length;
}

function stage(focus = true, slide = false) {
  const card = $('#current-card');
  const s = topic.statements.find(x => x.id === queue[0]);
  if (!s) {
    queue = [];
    return paint();
  }
  if (accepted && !guest) prefetch();
  if (!guest && !$('#topic-consent')) {
    $('#participate').insertAdjacentHTML('beforebegin', topicConsent(topic, accepted, witnessConsent));
    $('#answer-consent').onchange = e => {
      accepted = e.target.checked;
      updateChoices();
    };
    const witness = $('#witness-consent');
    if (witness) witness.onchange = e => { witnessConsent = e.target.checked; };
  }
  // Keep the controls and focus in place while only the prompt changes.
  if (!slide || !card.querySelector('.ballot')) {
    card.innerHTML = `<section class="ballot">
      <div class="meta"><strong>你怎麼看這個觀點？</strong><small class="progress-count"></small></div>
      <div class="prompt-window" aria-live="polite" aria-atomic="true" tabindex="0"></div>
      <p id="blind-purpose">${guest ? '點選選項後登入，再確認要回答的觀點。預覽不會送出回答。' : '點選後立即送出，跳過也會記錄，稍後可改答。'}</p>
      ${voteChoices()}
      ${!guest && continuous ? btn('skip', '略過立場題（不記錄）') : ''}
      <a href="#results">先看看目前結果 →</a></section>`;
  }
  card.querySelector('.progress-count').textContent = viewer ? `已回答 ${viewer.answered.length} 個觀點` : '';
  const prompt = card.querySelector('.prompt-window');
  prompt.innerHTML = `<div class="${slide ? 'slide-in' : ''}">
    ${s.kind === 'anchor' ? '<small>立場題 · 用於比較不同立場</small>' : ''}
    <h2 id="blind-question" tabindex="-1">${esc(s.text)}</h2></div>`;
  prompt.scrollTop = 0;
  const skip = card.querySelector('[data-act="skip"]');
  if (skip) skip.hidden = s.kind !== 'anchor';
  function updateChoices() {
    for (const button of card.querySelectorAll('[data-act="vote"]')) {
      button.disabled = !guest && !accepted;
      button.setAttribute('aria-describedby', 'blind-question blind-purpose');
    }
  }
  updateChoices();
  if (focus && reader.parentElement.dataset.mode === 'participate') {
    const target = !guest && !accepted ? $('#answer-consent') : $('#blind-question');
    target.focus({preventScroll:true});
    target.scrollIntoView({block:'nearest'});
  }
}
async function readMine(save) {
  await identity();
  const kp = await keypair();
  const { nonce } = await api('/reauth', { receiver: kp.publicKey });
  await login();
  const { responses } = await api('/responses/mine', {
    nonce,
    receiver: kp.publicKey,
    reauth_proof: 'new_session',
  });
  const out = {};
  for (const r of responses)
    out[r.statement_id] = await open(
      kp.privateKey,
      ['mine', topic.id, r.statement_id, nonce, r.version].join('/'),
      r.box,
    );
  mine = out;
  paint();
  panel();
  if (save)
    download({
      topic: topic.id,
      statements: topic.statements.filter((s) => viewer.own.includes(s.id)),
      responses: responses.map(({ box, ...r }) => ({
        ...r,
        answer: options[mine[r.statement_id]],
      })),
    });
  msg('已讀取本人回應。');
}
function create() {
  reader.hidden = true;
  work.innerHTML = `<h1>發起話題</h1><p>${esc($('.board-rules')?.textContent)}</p><form><p>公開假名陳述，主機可識別作者。立場題定義甲乙，兩方均達門檻才顯示共識。發布後不可改題。</p>
 ${source ? '<p>將關聯目前的公開討論串，並沿用本看板權限。</p>' : ''}
 ${[
   ['title', '標題', 160],
   ['prompt', '問題', 2000],
   ['context', '背景與正反理由', 8000],
   ['anchor_text', '立場題', 500],
   ['one', '種子陳述一', 500],
   ['two', '種子陳述二', 500],
   ['three', '種子陳述三', 500],
 ]
   .map(
     ([id, name, n]) =>
       `<label>${name}<textarea required name="${id}" maxlength="${n}"></textarea></label>`,
   )
   .join('')}
 <fieldset id="references"><legend>參考報導（選填，最多 10 篇）</legend></fieldset>
 <button type="button" id="add-reference">新增報導來源</button>
 <label>截止時間（90 天內）<input required type="datetime-local" name="end"></label><label>匯出<select name="export_mode"><option value="aggregates_only">僅安全彙總</option><option value="no_external_analysis">禁止外部匯出</option></select></label><button>預覽</button></form><section id="preview" hidden></section>`;
  const form = work.querySelector('form');
  let sourceCount = 0;
  function addReference() {
    if (sourceCount >= 10) return;
    const i = ++sourceCount;
    $('#references').insertAdjacentHTML('beforeend', `<section>
      <label>公開 HTTPS 來源 ${i}<input type="url" name="ref_${i}_url" maxlength="2048"></label>
      <label>報導標題（選填）<input name="ref_${i}_title" maxlength="300"></label>
      <label>媒體名稱（選填）<input name="ref_${i}_publisher" maxlength="120"></label>
      <label>報導焦點（選填，由發起者依原文整理）<textarea name="ref_${i}_viewpoint" maxlength="1000"></textarea></label></section>`);
    $('#add-reference').disabled = sourceCount >= 10;
  }
  addReference();
  $('#add-reference').onclick = addReference;
  form.oninput = () => {
    $('#preview').hidden = true;
    draft = null;
  };
  form.onsubmit = (e) => {
    e.preventDefault();
    const fields = Object.fromEntries(new FormData(form));
    const refs = [];
    for (let i = 1; i <= sourceCount; i++) {
      const row = Object.fromEntries(['url','title','publisher','viewpoint'].map(k => [k, String(fields['ref_'+i+'_'+k] ?? '').trim()]));
      if (!row.url && Object.values(row).some(Boolean)) {
        msg('每篇報導焦點必須附來源連結。');
        return;
      }
      if (row.url) refs.push(Object.fromEntries(Object.entries(row).filter(([,v])=>v)));
    }
    if (refs.some(r => !r.url.startsWith('https://')) || new Set(refs.map(r => r.url)).size !== refs.length) {
      msg('請使用不重複的公開 HTTPS 來源。');
      return;
    }
    const { end, one, two, three, ...v } = Object.fromEntries(Object.entries(fields).filter(([k])=>!k.startsWith('ref_')));
    draft = {
      ...v,
      mode: 'consensus_v1',
      intent_id: uid(),
      seed_statements: [one, two, three],
      ...(source ? {source_thread_id: source} : {}),
      closes_at: new Date(end).toISOString(),
      source_urls: refs.map(r => r.url),
      ...(refs.some(r => r.title || r.publisher || r.viewpoint) ? {source_references: refs} : {}),
    };
    const preview = $('#preview');
    const sections = [
      ...(source ? [['關聯討論', source]] : []),
      ['問題', v.prompt],
      ['背景與正反理由', v.context],
      ['立場題', v.anchor_text],
      ['種子陳述一', one],
      ['種子陳述二', two],
      ['種子陳述三', three],
      ...refs.map(r => ['參考報導', [r.title, r.publisher, r.url, r.viewpoint ? '報導焦點：'+r.viewpoint : ''].filter(Boolean).join(' · ')]),
      ['截止時間', displayTime(draft.closes_at)],
      ['匯出', v.export_mode === 'aggregates_only' ? '僅安全彙總' : '禁止外部匯出'],
    ];
    preview.innerHTML =
      '<h2 tabindex="-1">公開預覽 · ' +
      esc(v.title) +
      '</h2>' +
      sections
        .filter(([, value]) => value)
        .map(([label, value]) => '<p><b>' + label + '</b><br>' + esc(value) + '</p>')
        .join('') +
      btn('publish-topic', '確認公開', '', '');
    preview.hidden = false;
    preview.querySelector('h2').focus();
  };
}
async function refresh() {
  topic = await api(topicSuffix());
  if (viewer) await identity();
  prepareCards();
  paint();
  panel();
}
async function action(act, id, method) {
  if (act === 'login') {
    const provider = createRecaptchaIntegrityProvider({
      siteKey: globalThis.__ELIX_RUNTIME_CONFIG__.recaptchaSiteKey,
    });
    await loginV3Passkey({
      relayBaseUrl: location.origin,
      getClientIntegrity: () => provider.execute('auth_login'),
    });
    new BroadcastChannel('elix-consensus-login').postMessage('ok');
    msg('已登入，可以回到原題。');
    window.close();
    return;
  }
  if (act === 'relation') {
    // id is the canonical destination path generated from the public directory.
    if (!source || parts[1] !== 'boards' ||
        !/^\/boards\/[A-Za-z0-9_-]+\/deliberations\/[a-f0-9-]{36}$/.test(id)) return;
    if (!['POST', 'DELETE'].includes(method)) return;
    const body = {board_id: parts[2], thread_id: source};
    const endpoint = '/api/v3' + id;
    try {
      await api('/related-threads', body, method, endpoint);
    } catch (e) {
      if (e.code !== 'login_required') throw e;
      await login();
      await api('/related-threads', body, method, endpoint);
    }
    location.reload();
    return;
  }
  if (act === 'publish-topic') {
    try {
      const t = await api('', draft);
      location.assign(base(t.board) + '/' + t.id);
    } catch (e) {
      if (e.code !== 'login_required') throw e;
      await login();
      const t = await api('', draft);
      location.assign(base(t.board) + '/' + t.id);
    }
    return;
  }
  if (act === 'share') {
    await navigator.clipboard.writeText(location.origin + url.pathname);
    msg('已複製公開網址');
    return;
  }
  if (act === 'export') {
    download(await api('/exports', { kind: 'aggregates', cohort, intent_id: uid() }));
    return;
  }
  if (act === 'mine' || act === 'download') return readMine(act === 'download');
  if (act === 'compose') {
    if (reader.hidden) {
      queue = [];
      ahead = null;
      panel();
    }
    history.replaceState(null, '', '#discussion');
    selectMode();
    $('#proposal')?.focus();
    return;
  }
  if (act === 'start' || act === 'answer' || (act === 'vote' && guest)) {
    // Preview choices only initiate login. Never reuse the choice as a statement ID.
    const statementId = act === 'answer' ? id : '';
    await identity();
    if (viewer.queue_unavailable) {
      queue = [];
      paint();
      throw { code: 'analysis_key_unavailable' };
    }
    continuous = !statementId;
    finished = false;
    completed.clear();
    ahead = null;
    if (viewer.queue.some(sid => !topic.statements.some(s => s.id === sid)))
      topic = await api(topicSuffix());
    queue = statementId ? [statementId] : nextCards(topic.statements, viewer, completed, true);
    history.replaceState(null, '', queue.length ? '#participate' : '#results');
    selectMode();
    if (!queue.length) {
      finished = true;
      paint();
      panel();
      reader.querySelector('.topic-modes [href="#results"]')?.focus();
      return;
    }
    panel();
    return stage();
  }
  if (act === 'skip') {
    return advance();
  }
  if (act === 'vote') {
    if (!accepted || !$('#answer-consent')?.checked) return;
    const includeWitness = topic.witness_available === true && witnessConsent;
    const sid = queue[0],
      v = viewer.versions[sid] || 0;
    if (!pending || pending.sid !== sid || pending.choice !== id || pending.v !== v || Boolean(pending.body.witness_consent) !== includeWitness) {
      const k = await api('/response-key', {});
      const box = await seal(
        k.peer,
        [topic.id, sid, k.participant_key, v + 1, k.key_id].join('/'),
        Number(id),
      );
      pending = {
        sid,
        choice: id,
        v,
        body: {
          box,
          key_id: k.key_id,
          mode: 'consensus_v1',
          supersedes: v,
          consent: true,
          ...(includeWitness ? { witness_consent: true } : {}),
          intent_id: uid(),
        },
      };
    }
    await api('/statements/' + sid + '/vote', pending.body, 'PUT');
    pending = null;
    delete mine[sid];
    viewer.versions[sid] = v + 1;
    if (!viewer.answered.includes(sid)) viewer.answered.push(sid);
    viewer.reconfirm = viewer.reconfirm.filter((x) => x !== sid);
    return advance();
  }
  if (!viewer || act === 'viewer') await identity();
  if (act === 'withdraw' || act === 'delete') {
    if (!confirm(act === 'delete' ? '永久撤回這句陳述？' : '撤回這一題的回答？')) return;
    await api(
      '/statements/' + id + (act === 'withdraw' ? '/vote' : ''),
      {
        intent_id: uid(),
        ...(act === 'withdraw'
          ? { supersedes: viewer.versions[id] }
          : { expected_version: topic.version }),
      },
      'DELETE',
    );
    delete mine[id];
  } else if (act === 'propose')
    await api('/statements', {
      intent_id: uid(),
      text: $('#proposal').value,
      source_thread_id: $('#source')?.value || undefined,
    });
  else if (act === 'reply')
    await api('/replies', {
      intent_id: uid(),
      text: $('#reply').value,
      statement_id: $('#target').value,
    });
  else if (act !== 'viewer') {
    const [target_id, case_id] = id.split(':');
    const reason_code = prompt(
      '依看板討論規則，填入理由碼：spam、duplicate、harassment、off_topic、appeal、review、mistake、completed 或 policy',
      act === 'appeal' ? 'appeal' : 'policy',
    );
    if (!reason_code) return;
    await api('/moderation', {
      action: act,
      target_id,
      case_id,
      original_id: $('#original')?.value,
      reason_code,
      expected_version: topic.version,
      intent_id: uid(),
    });
  }
  await refresh();
  msg('已更新');
}
document.addEventListener('click', async (e) => {
  const button = e.target.closest('[data-act]');
  if (!button || busy) return;
  busy = true;
  button.disabled = true;
  msg('');
  try {
    await action(button.dataset.act, button.dataset.id, button.dataset.method);
  } catch (err) {
    msg(
      (reasons[err.code] || '操作未完成，請重試') +
        (err.retry_after ? ' · ' + err.retry_after + ' 秒' : ''),
    );
    notice.scrollIntoView({block:'center'});
    if (err.statement_id)
      notice.insertAdjacentHTML('beforeend', btn('answer', '前往原句', err.statement_id));
  } finally {
    busy = false;
    button.disabled = button.dataset.act === 'vote' && !guest && !accepted;
  }
});
if (publicTopic || (parts[4] && parts[3] === 'deliberations')) {
  try {
    topic = await api(topicSuffix());
    const key = 'consensus_seen_' + topic.id;
    try {
      previous = Number(localStorage.getItem(key));
      localStorage.setItem(key, String(Math.floor(Date.now() / 1000)));
    } catch {}
    try {
      viewer = await api('/viewer', {});
    } catch (err) { guest = err.code === 'login_required'; }
    if (viewer?.queue?.some(id => !topic.statements.some(s => s.id === id)))
      topic = await api(topicSuffix());
    prepareCards();
    if (finished && !location.hash && !url.searchParams.has('cohort')) history.replaceState(null, '', '#results');
    paint();
    panel();
    window.addEventListener('hashchange', () => {
      if (location.hash === '#viewpoints' || reader.querySelector('#viewpoints')) {
        paint();
        if (location.hash !== '#viewpoints' && viewpointsReturn) {
          const saved = viewpointsReturn;
          viewpointsReturn = null;
          window.scrollTo(0, saved.y);
          const trigger = reader.querySelector('a[data-viewpoints]');
          trigger?.focus({ preventScroll: true });
        }
        return;
      }
      selectMode();
    });
    reader.addEventListener('click', e => {
      const pick = e.target.closest('a[data-compare-mode]');
      if (pick && hasReports(topic)) {
        e.preventDefault();
        compareSelection = compareMode(pick.dataset.compareMode);
        const next = new URL(location.href);
        if (compareSelection === 'compare') next.searchParams.delete('cohort');
        else next.searchParams.set('cohort', compareSelection);
        next.hash = '#results';
        history.replaceState(null, '', next.pathname + next.search + next.hash);
        const anchor = pick.closest('article')?.id;
        paint();
        const again = reader.querySelector('.compare-switch [data-compare-mode="' + compareSelection + '"]');
        again?.focus({ preventScroll: true });
        if (anchor) document.getElementById(anchor)?.scrollIntoView({ block: 'nearest' });
        return;
      }
      const open = e.target.closest('a[data-viewpoints]');
      if (open) {
        e.preventDefault();
        viewpointsReturn = { y: window.scrollY, el: open };
        history.pushState(null, '', '#viewpoints');
        paint();
        reader.querySelector('#viewpoints h2')?.focus({ preventScroll: true });
        window.scrollTo(0, 0);
        return;
      }
      const back = e.target.closest('a[data-viewpoints-back]');
      if (back) {
        e.preventDefault();
        if (viewpointsReturn) history.back();
        else { history.replaceState(null, '', '#results'); paint(); }
        return;
      }
      const link = e.target.closest('a[href^="#"]');
      if (!link || reader.hidden || !['#participate', '#results', '#discussion'].includes(link.hash)) return;
      e.preventDefault();
      history.pushState(null, '', link.hash);
      selectMode();
      const active = reader.querySelector('.topic-modes [aria-current="true"]');
      active?.focus({preventScroll:true});
      active?.parentElement.scrollIntoView({block:'nearest'});
    });
    const deferRefresh = () => reader.hidden || busy ||
      (queue.length && reader.parentElement.dataset.mode === 'participate');
    setInterval(async () => {
      if (deferRefresh()) return;
      try {
        const updated = await api(topicSuffix());
        if (deferRefresh()) return;
        const changed = updated.statements.some(s => !topic.statements.some(old => old.id === s.id)) ||
          queue.some(id => !updated.statements.some(s => s.id === id));
        if (changed && viewer && updated.status === 'collecting') {
          const state = await api('/viewer', {});
          if (deferRefresh()) return;
          viewer = state;
        }
        topic = updated;
        if (changed) prepareCards();
        paint();
      } catch {
        $('#topic-info').replaceChildren();
        reader.textContent = '暫時無法取得安全結果。';
      }
    }, 60000);
  } catch {
    msg('暫時無法載入話題。');
  }
} else if ((standalone && parts[2]==='review') || (parts[3] === 'deliberations' && url.searchParams.get('review') === '1')) {
  reader.hidden = true;
  document.title = '主持人審核 · Elix';
  const { mountReview } = await import('./editorial_review.mjs');
  await mountReview(work, { api, login, msg, reasons, board: standalone ? "elix:public" : parts[2] });
} else if (standalone && !parts[2] && url.searchParams.has('create')) {
  try { await api('/editorial/list', {}); create(); } catch { msg('請先以指定主持人登入審核頁。'); }
} else if (parts[3] === 'deliberations' && url.searchParams.has('create') && $('.board-rules'))
  create();
