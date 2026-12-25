import { base, displayTime, esc } from './consensus_view.mjs';
const fields = [
  ['title', '話題標題', 160, 1],
  ['prompt', '開放問題', 2000, 3],
  ['context', '背景與來源說明', 8000, 4],
  ['anchor_text', '立場題', 500, 2],
];
const errors = {
  invalid_focus: '請重新開啟草稿，逐篇核對報導焦點。',
  draft_unavailable: '稿件已處理、到期或來源有變動。請回到清單核對。',
  news_unavailable: '目前無法核對新聞來源，未發布。請稍後再試。',
  duplicate_topic: '已有相同標題的話題，請先比對。',
  consent_required: '請確認登入身分並同意發布。',
  not_found: '尚未開放主持人審核。',
  stale_version: '其他主持人已更新此稿。請保留你的修改，再回清單開啟最新版。',
  board_restricted: '只有指定主持人可以審核。',
};
const button = (name, label, cls = 'light') =>
  '<button type="button" class="' + cls + '" data-review="' + name + '">' + label + '</button>';
const field = (name, label, max, rows, text) =>
  '<label>' +
  label +
  '<textarea required rows="' +
  rows +
  '" maxlength="' +
  max +
  '" name="' +
  name +
  '">' +
  esc(text) +
  '</textarea></label>';
const format = (s) => esc(s).replaceAll('\n', '<br>');

export function sourceLink(id, item) {
  try {
    const url = new URL(item.url);
    if (url.protocol !== 'https:' || url.username || url.password) throw Error();
    return (
      '<a class="nd-source" target="_blank" rel="noopener noreferrer" href="' +
      esc(url.href) +
      '"><small>' +
      esc(id) +
      ' · ' +
      esc(url.hostname) +
      ' ↗</small><strong>' +
      esc(item.text) +
      '</strong></a>'
    );
  } catch {
    return '<span>無效來源</span>';
  }
}

const focusFor = (v, ref) => v.source_focus?.find((row) => row.ref === ref)?.focus ?? '';

export function focusEditor(d, v) {
  return '<h3>報導焦點</h3><small>AI 僅依標題整理。請逐篇核對，避免推測媒體立場。每篇限 160 字。</small>' +
    d.refs.map((ref, i) => sourceLink(ref, d.evidence[ref]) +
      field('focus_' + i, '報導焦點 ' + esc(ref), 160, 2, focusFor(v, ref))).join('');
}

export function preview(d, v, end) {
  return (
    '<div class="nd-preview"><span class="tag">公開預覽</span><h2 tabindex="-1">' +
    esc(v.title) +
    '</h2><small>AI 協作 · 由 ' +
    esc(d.handle) +
    ' 審定發布 · ' +
    esc(d.board) +
    '</small>' +
    '<p>' +
    format(v.prompt) +
    '</p><p>' +
    format(v.context) +
    '</p><h3>立場題</h3><blockquote>' +
    format(v.anchor_text) +
    '</blockquote><h3>起始陳述</h3><ol>' +
    v.seed_statements.map((s) => '<li>' + format(s) + '</li>').join('') +
    '</ol><h3>公開引用</h3>' +
    d.refs.map((k) => sourceLink(k, d.evidence[k]) +
      '<p>報導焦點：' + format(focusFor(v, k)) + '</p>').join('') +
    '<p>截止於 ' +
    displayTime(end) +
    ' · 僅匯出安全彙總</p></div>'
  );
}

export async function mountReview(root, { api, login, msg, reasons, board }) {
  const parent = base(board);
  const call = (op, p = {}) => api('/editorial/' + op, p);
  const find = (s) => root.querySelector(s);
  const header = '<a href="' + parent + '">← 話題列表</a>';
  let busy = false,
    active,
    dirty = false,
    ready;
  root.className = 'nd';
  root.closest('main').classList.add('nd-main');
  const warn = (e) => {
    if (dirty) {
      e.preventDefault();
      e.returnValue = '';
    }
  };
  window.addEventListener('beforeunload', warn);
  window.addEventListener('pagehide', () => {
    root.replaceChildren();
    active = null;
    ready = null;
  });
  window.addEventListener('pageshow', (e) => {
    if (e.persisted) location.reload();
  });

  async function run(fn) {
    if (busy) return;
    busy = true;
    msg('');
    root.inert = true;
    try {
      await fn();
    } catch (e) {
      if (e.code === 'login_required' && active) {
        ready = null;
        find('#nd-preview').hidden = true;
        msg('登入已過期。請在新視窗登入原帳號後再操作，修改仍保留在此頁。');
        if (!find('[data-review="reauth"]')) {
          root.insertAdjacentHTML('afterbegin', button('reauth', '重新登入'));
        }
        find('[data-review="reauth"]').scrollIntoView({ block: 'center' });
      } else if (e.code === 'login_required') {
        root.innerHTML =
          header +
          '<h1>主持人審核</h1><p>請以主持人帳號登入。</p>' +
          button('login', '登入 Elix', '');
        dirty = false;
        active = null;
      } else {
        const note = errors[e.code] || reasons[e.code] || '操作未完成，請重試。';
        if (!active) root.innerHTML = header + '<h1>主持人審核</h1>' + button('list', '重新載入');
        msg(note);
      }
    } finally {
      root.inert = false;
      busy = false;
      const h = find('[tabindex="-1"]');
      if (h?.matches(':not([hidden])') && document.activeElement === document.body) h.focus();
    }
  }
  async function list() {
    const { drafts, board: title } = await call('list');
    active = null;
    ready = null;
    dirty = false;
    root.innerHTML =
      header +
      '<div class="nd-head"><div><small>' +
      esc(title) +
      '</small><h1 tabindex="-1">主持人審核</h1></div>' +
      (board==='elix:public'?'<a class="button" href="/deliberations?create=1">發起話題</a>':'') +
      button('list', '重新整理') +
      '</div>' +
      '<h2>待審稿件 · ' +
      drafts.length +
      '</h2>' +
      (drafts
        .map(
          (d) =>
            '<article class="nd-row"><div><small class="tag">' +
            (d.version ? '已編輯 · 第 ' + d.version + ' 版' : 'AI 初稿') +
            '</small><h3>' +
            esc(d.title) +
            '</h3><small>' +
            esc(d.publisher_count) +
            ' 家媒體 · 來源有效至 ' +
            displayTime(d.expires_at) +
            '</small></div><button type="button" data-review="open" data-id="' +
            esc(d.event) +
            '" data-rev="' +
            esc(d.revision) +
            '">審閱 →</button></article>',
        )
        .join('') ||
        '<section><h3>沒有待審稿件</h3><p>新草稿完成驗證後會出現在這裡。</p></section>');
  }
  function edit(d) {
    active = d;
    ready = null;
    dirty = false;
    const v = d.fields;
    root.innerHTML =
      button('list', '← 待審清單') +
      '<div class="nd-head"><div><small>' +
      esc(d.board) +
      ' · ' +
      esc(d.handle) +
      '</small><h1 tabindex="-1">審閱話題</h1></div><span id="nd-version" class="tag">' +
      (d.version ? '已儲存 · 第 ' + d.version + ' 版' : 'AI 初稿') +
      '</span></div>' +
      '<div class="nd-grid"><div><section><h2>新聞來源</h2><small>' +
      esc(d.publisher_count) +
      ' 家媒體 · ' +
      d.refs.length +
      ' 篇公開引用</small>' +
      d.refs.map((k) => sourceLink(k, d.evidence[k])).join('') +
      '<details><summary>其他報導與模型資訊</summary>' +
      Object.keys(d.evidence)
        .filter((k) => !d.refs.includes(k))
        .map((k) => sourceLink(k, d.evidence[k]))
        .join('') +
      '<small>' +
      esc(d.model) +
      ' · 事件第 ' +
      esc(d.revision) +
      ' 版<br>來源有效至 ' +
      displayTime(d.expires_at) +
      '</small></details></section>' +
      '<section class="nd-private"><small>僅供審核 · 不公開</small><h3>待查證事項</h3><p>' +
      format(d.uncertainty) +
      '</p><h3>AI 提出的取捨</h3><p>' +
      format(d.rationale) +
      '</p>' +
      '<h3>同標題或共用來源的話題</h3>' +
      (d.related
        .map(
          (t) =>
            '<p><a target="_blank" rel="noopener" href="' +
            parent +
            '/' +
            encodeURIComponent(t.id) +
            '">' +
            esc(t.title) +
            ' ↗</a></p>',
        )
        .join('') || '<small>未找到相符話題</small>') +
      '<details><summary>對照 AI 原稿</summary>' +
      Object.entries(d.original)
        .flatMap(([key, value]) => key === 'source_focus'
          ? value.map(({ref, focus}) => '報導焦點 ' + ref + ' · ' + focus)
          : [value])
        .flat()
        .map((x) => '<p>' + format(x) + '</p>')
        .join('') +
      '</details></section></div>' +
      '<form id="nd-edit"><section><h2>公開內容</h2><small>請核對事實與提案。每句只保留一項可同意或不同意的主張。</small>' +
      fields.map(([k, label, max, rows]) => field(k, label, max, rows, v[k])).join('') +
      focusEditor(d, v) +
      '<h3>起始陳述</h3><div id="nd-seeds">' +
      v.seed_statements.map((s, i) => field('seed', '陳述 ' + (i + 1), 500, 2, s)).join('') +
      '</div>' +
      button('add', '新增陳述') +
      button('remove', '移除末句') +
      '<div class="nd-bar">' +
      button('save', '儲存修改') +
      button('reject', '拒絕此稿', 'light nd-danger') +
      '</div></section>' +
      '<section><h2>發布設定</h2><label>截止時間（裝置當地時間，90 天內）<input type="datetime-local" name="end" required></label>' +
      '<small>儲存修改只會保留公開內容，截止時間在發布時設定。</small><div><button>預覽發布</button></div></section></form></div>' +
      '<section hidden id="nd-reject"><h2 tabindex="-1">拒絕這個新聞事件？</h2><p>拒絕後，同一事件即使新增報導也不會再送審。未儲存的修改會捨棄。</p><label>拒絕原因（僅供內部紀錄）<textarea maxlength="500" required></textarea></label>' +
      button('cancel', '取消') +
      button('confirm-reject', '確認拒絕', 'nd-danger light') +
      '</section>' +
      '<section hidden id="nd-preview"></section>';
    const end = new Date(Date.now() + 14 * 86400000);
    find('[name=end]').value = new Date(end.getTime() - end.getTimezoneOffset() * 60000)
      .toISOString()
      .slice(0, 16);
    const form = find('#nd-edit');
    form.oninput = changed;
    form.onsubmit = (e) => {
      e.preventDefault();
      if (busy) return;
      const data = values();
      if (!data) return;
      const date = new Date(find('[name=end]').value);
      if (!(date > Date.now() && date - Date.now() <= 90 * 86400000)) {
        msg('請設定未來 90 天內的截止時間。');
        return;
      }
      msg('');
      ready = {
        ...payload(),
        fields: data,
        closes_at: date.toISOString(),
        handle: d.handle,
      };
      find('#nd-reject').hidden = true;
      const box = find('#nd-preview');
      box.innerHTML =
        preview(d, data, ready.closes_at) +
        '<label><input type="checkbox" required> 我已核對新聞來源，同意以我的帳號公開發布。發布後不能直接改題。</label>' +
        button('cancel', '繼續編輯') +
        button('publish', '核准並發布', '');
      box.hidden = false;
      box.querySelector('h2').focus();
    };
  }
  function changed() {
    ready = null;
    dirty = true;
    find('#nd-preview').hidden = true;
    find('#nd-reject').hidden = true;
    find('#nd-version').textContent = '尚未儲存';
    msg('');
  }
  function values() {
    const form = find('#nd-edit');
    for (const el of form.querySelectorAll('textarea')) {
      el.setCustomValidity(el.value.trim() ? '' : '請填寫內容');
      if (!el.reportValidity()) return;
    }
    const data = new FormData(form);
    return {
      ...Object.fromEntries(fields.map(([k]) => [k, data.get(k).trim()])),
      source_focus: active.refs.map((ref, i) => ({ ref, focus: data.get('focus_' + i).trim() })),
      seed_statements: data.getAll('seed').map((x) => x.trim()),
    };
  }
  const payload = () => ({
    event: active.event,
    revision: active.revision,
    version: active.version,
  });
  root.addEventListener('input', (e) => e.target.setCustomValidity?.(''));
  root.addEventListener('click', (e) => {
    const b = e.target.closest('[data-review]');
    if (!b || busy) return;
    const op = b.dataset.review;
    if (op === 'add' || op === 'remove') {
      const group = find('#nd-seeds'),
        n = group.children.length;
      if (op === 'add' && n < 10) {
        group.insertAdjacentHTML('beforeend', field('seed', '陳述 ' + (n + 1), 500, 2, ''));
        group.lastElementChild.querySelector('textarea').focus();
      } else if (op === 'remove' && n > 3) group.lastElementChild.remove();
      else {
        msg('請保留 3 至 10 句起始陳述。');
        return;
      }
      changed();
      return;
    }
    if (op === 'cancel' || op === 'reject') {
      find('#nd-preview').hidden = true;
      ready = null;
      find('#nd-reject').hidden = op === 'cancel';
      if (op === 'reject') find('#nd-reject textarea').focus();
      else find('#nd-edit textarea').focus();
      return;
    }
    if (op === 'list' && dirty && !confirm('捨棄尚未儲存的修改？')) return;
    if (op === 'publish' && (!ready || !find('#nd-preview input').reportValidity())) return;
    const reason = find('#nd-reject textarea');
    if (op === 'confirm-reject' && (!reason.reportValidity() || !reason.value.trim())) {
      msg('請填寫拒絕原因。');
      return;
    }
    const data = op === 'save' ? values() : null;
    if (op === 'save' && !data) return;
    run(async () => {
      if (op === 'reauth') {
        await login();
        const current = await call('open', payload());
        if (current.handle !== active.handle) {
          dirty = false;
          await list();
          msg('登入帳號已變更，請重新審閱。');
          return;
        }
        b.remove();
        msg('已重新登入，請再次確認內容。');
      }
      if (op === 'login') {
        await login();
        await list();
      }
      if (op === 'list') await list();
      if (op === 'open')
        edit(await call('open', { event: b.dataset.id, revision: Number(b.dataset.rev) }));
      if (op === 'save') {
        const res = await call('save', { ...payload(), fields: data });
        active.version = res.version;
        ready = null;
        dirty = false;
        find('#nd-preview').hidden = true;
        find('#nd-version').textContent = '已儲存 · 第 ' + res.version + ' 版';
        msg('已儲存修改，尚未發布。');
      }
      if (op === 'confirm-reject') {
        await call('reject', { ...payload(), reason: reason.value.trim() });
        dirty = false;
        active = null;
        await list();
        msg('已拒絕草稿。');
      }
      if (op === 'publish') {
        const { topic } = await call('publish', { ...ready, consent: true });
        dirty = false;
        location.assign(parent + '/' + encodeURIComponent(topic));
      }
    });
  });
  root.innerHTML = '<p role="status">正在確認主持人權限…</p>';
  await run(list);
}
