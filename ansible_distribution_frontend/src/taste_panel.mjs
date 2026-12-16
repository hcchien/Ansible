import { suggest } from './taste_assist.mjs';
import { compare } from './taste.mjs';
import { escapeHtml as e } from './forum_shell_renderer.mjs';
const labels = {
  food: '美食',
  film: '電影',
  self: '自費',
  independent: '自主體驗無合作',
  gift: '贈品或招待',
  paid: '有償合作',
  related: '關係人',
  unknown: '未揭露',
  like: '喜歡',
  dislike: '不喜歡',
  skip: '略過',
  none: '沒試過',
  ambience: '環境',
  flavor: '口味',
  service: '服務',
  story: '劇情',
  acting: '演技',
  latest: '最新',
  popular: '熱門',
  near: '品味相近',
  explore: '探索不同品味',
  report: '檢舉',
  hold: '暫停推薦 24 小時',
  release: '解除',
  appeal: '申訴',
  disclosure: '利益揭露',
  duplicate: '重複',
  experience: '體驗疑義',
  correction: '更正',
};
const link = (board, r) =>
  '<a href="#/boards/' +
  encodeURIComponent(board) +
  '/threads/' +
  encodeURIComponent(r.post_id) +
  '">' +
  e(r.title || '原文') +
  '</a>';
function select(id, title, options, chosen) {
  return (
    '<label>' +
    title +
    ' <select id="' +
    id +
    '">' +
    options
      .map(
        (k) =>
          '<option value="' +
          k +
          '" ' +
          (chosen === k ? 'selected' : '') +
          '>' +
          (labels[k] || '未選') +
          '</option>',
      )
      .join('') +
    '</select></label>'
  );
}
const button = (action, title) =>
  '<button type="button" data-do="' + action + '">' + title + '</button>';
const empty = () => ({ reader: {}, follow: [], blocked: [] });
export function registerTaste(session, resolveBoard) {
  let owner,
    store = {};
  function sync() {
    const id = session.getState().viewModel.subjectDid;
    if (owner !== id) {
      owner = id;
      store = {};
    }
  }
  const panels = new Set();
  session.onAccountChange(sync);
  customElements.define(
    'elix-taste',
    class extends HTMLElement {
      async connectedCallback() {
        const generation = (this.generation = (this.generation ?? 0) + 1);
        const key = this.getAttribute('board');
        const pilot = resolveBoard ? await resolveBoard(key) : key;
        const board = typeof pilot === 'string' ? pilot : pilot?.id;
        const domains = ['food', 'film'].filter(
          (d) => !pilot?.taste_domains || pilot.taste_domains.includes(d),
        );
        if (!domains.length) return;
        if (!this.isConnected || generation !== this.generation || !board) return;
        sync();
        const post = this.getAttribute('thread');
        if (!/^[a-zA-Z0-9_-]+$/.test(board) || !post || post.includes('/')) return;
        const base = '/api/v3/boards/' + board + '/taste/',
          resource = 'reviews/' + encodeURIComponent(post),
          root = this.shadowRoot || this.attachShadow({ mode: 'open' });
        let domain = domains[0],
          mode = 'latest',
          enabled = false,
          only = false,
          target = '',
          serial = 0,
          meta,
          items = [],
          rows = [],
          user = owner;
        const $ = (id) => root.getElementById(id);
        const api = async (path, method = 'GET', payload) => {
          const res = await fetch(base + path, {
            method,
            cache: 'no-store',
            credentials: method === 'GET' ? 'omit' : 'same-origin',
            headers: payload ? { 'content-type': 'application/json' } : {},
            body: payload
              ? JSON.stringify({
                  intent_id: crypto.randomUUID(),
                  revision: meta.revision,
                  version: meta.version,
                  ...payload,
                })
              : undefined,
          });
          if (!res.ok)
            throw Error(
              { 401: '請先登入', 403: '未達板規或權限不足', 409: '版本已變更，請重新讀取' }[
                res.status
              ] || '目前無法確認授權，暫停配對',
            );
          return res.json();
        };
        const state = () => (store[domain] ??= empty());
        const style = `<style>
:host{display:block;min-width:0;color:var(--text,CanvasText);font:inherit;overflow-wrap:anywhere}
*{box-sizing:border-box}
section{padding:clamp(12px,3vw,22px);border:1px solid var(--border,#8888);border-radius:16px;margin:12px 0;background:var(--surface,Canvas);line-height:1.55}
button,select,input,textarea{font:inherit;font-size:max(1rem,1em);background:var(--surface,Canvas);color:inherit;padding:9px 12px;border-radius:10px;border:1px solid var(--muted,CanvasText);margin:4px 0;min-height:44px;min-width:0;max-width:100%}
button{cursor:pointer;color:var(--accent,LinkText);border-color:currentColor;margin-inline-end:6px;max-width:calc(100% - 6px)}
button[data-do=save],button[data-do=publish],button[data-do=toggle][aria-pressed=false]{background:var(--accent,#526b16);color:var(--on-accent,#fff);border-color:transparent;font-weight:600}
button:active{filter:brightness(.88)}
label{display:flex;min-height:44px;gap:8px;align-items:center;flex-wrap:wrap;margin:6px 0}
input[type=checkbox]{accent-color:var(--accent);width:22px;min-height:22px}
textarea,#search{width:100%}textarea{min-height:6em}
a{color:var(--accent,LinkText);text-decoration:underline}
p{line-height:1.6;margin:.7em 0}
summary{cursor:pointer;min-height:44px;padding:10px 0;font-weight:600}
article,details,.option{padding:10px 0;border-top:1px solid var(--border,#8886);margin-top:8px}
.option>label{justify-content:space-between;font-weight:600}
.reasons:not([hidden]){display:flex;gap:0 14px;flex-wrap:wrap}
.reasons label{flex:1 1 9em}
small{display:block}
:focus-visible{outline:3px solid var(--accent,Highlight);outline-offset:2px}
[role=status]:not(:empty){padding:12px 0;font-weight:600}
</style>`;
        function reset() {
          domain = domains[0];
          target = '';
          serial++;
          proposals = [];
          meta = undefined;
          items = [];
          enabled = false;
          mode = 'latest';
          only = false;
          rows = [];
          root.innerHTML = style + button('open', '找口味相近的人 · 公開心得');
        }
        async function load() {
          if (!navigator.onLine) return reset();
          proposals = [];
          const seq = ++serial;
          root.innerHTML = style + '<p role="status">正在載入公開心得…</p>';
          try {
            const [info, data] = await Promise.all([
              api(resource),
              api('candidates?domain=' + domain),
            ]);
            sync();
            if (seq !== serial || !thisElement.isConnected) return;
            if (owner !== user) {
              user = owner;
              reset();
              return;
            }
            if (!data.complete || data.catalog_version !== 1) throw Error('資料不完整');
            meta = { ...info, model: data.assist, paused: data.paused };
            if (data.paused) {
              enabled = false;
              mode = 'latest';
              only = false;
              data.reviews = [];
            }
            items = data.items;
            rows = data.reviews.filter((r) => !state().blocked.includes(r.author));
            render();
          } catch (err) {
            if (seq === serial)
              root.innerHTML =
                style +
                '<p role="alert">暫時無法確認公開授權，請檢查連線後再試。</p>' +
                button('open', '重試') +
                button('close', '離開');
          }
        }
        const thisElement = this;
        function render() {
          const { reader, follow } = state(),
            names = Object.fromEntries(items.map((i) => [i.item_id, i.name])),
            aspects = domain === 'food' ? ['flavor', 'ambience', 'service'] : ['story', 'acting'];
          const aspectOptions = aspects
            .map((k) => select('author' + k, labels[k], ['', 'like', 'dislike']))
            .join('');
          const opts = items
            .map((i) => '<option value="' + i.item_id + '">' + e(i.name) + '</option>')
            .join('');
          const rating = (k) =>
            select(k, e(names[k]), ['skip', 'like', 'dislike', 'none'], reader[k]?.sentiment);
          let html =
            '<section>' +
            button('close', '收合') +
            select('domain', '領域', domains, domain) +
            '<p>僅比對本領域的公開心得。私人選擇與關注只留本分頁記憶體，重新載入、登出後消失。合作皆為作者自述，可能不完整。</p>';
          const rev = meta.review;
          if (rev)
            html +=
              '<p>本文公開聲明 · ' +
              [rev.domain, rev.disclosure, rev.sentiment].map((x) => labels[x]).join(' · ') +
              (rev.experienced ? ' · 親身體驗' : ' · 非親身體驗') +
              '</p>';
          if (user === meta.author)
            html +=
              '<details><summary>讓這篇心得參與品味配對</summary><label>對象 <select id="item">' +
              opts +
              '</select></label><label><input type="checkbox" id="tried">親身體驗</label>' +
              select('opinion', '感受', ['', 'like', 'dislike']) +
              select('relation', '利益關係', [
                'unknown',
                'self',
                'independent',
                'gift',
                'paid',
                'related',
              ]) +
              (meta.model
                ? '<div><label>貼上本人選取的原文，僅在裝置分析<textarea autocomplete="off" spellcheck="false" maxlength="500" id="excerpt"></textarea></label>' +
                  button('suggest', '幫我整理這篇心得') +
                  '<div id="suggestions" role="status"></div></div>'
                : '') +
              aspectOptions +
              (meta.paused
                ? '<p>暫停新增配對，仍可撤銷授權。</p>'
                : button('publish', '預覽公開欄位')) +
              (rev ? button('withdraw', '撤銷授權並保留文章') : '') +
              '</details>';
          if (rev || meta.audit.length)
            html +=
              '<details><summary>檢舉、申訴與處置紀錄</summary>' +
              meta.audit
                .map(
                  (a) =>
                    '<p>' +
                    new Date(a.at).toLocaleString() +
                    ' ' +
                    labels[a.action] +
                    ' · ' +
                    labels[a.reason] +
                    '</p>',
                )
                .join('') +
              (rev && user
                ? select('reason', '理由', [
                    'disclosure',
                    'duplicate',
                    'experience',
                    'correction',
                  ]) +
                  ['report', 'appeal', 'hold', 'release'].map((k) => button(k, labels[k])).join('')
                : '') +
              '</details>';
          html +=
            '<div role="status" id="status"></div>' +
            (meta.paused
              ? '配對暫停，仍可撤銷授權。' + button('all', '全部清除')
              : button('toggle', enabled ? '停用品味配對' : '啟用本機配對')) +
            select(
              'mode',
              '排序',
              enabled ? ['latest', 'popular', 'near', 'explore'] : ['latest', 'popular'],
              mode,
            );
          if (enabled) {
            html +=
              '<details open><summary>我的品味</summary><p>只計入你選的「喜歡」或「不喜歡」。和同一位作者至少評過 5 項，才能比較品味。</p><label>搜尋名稱或分店<input type="search" id="search" autocomplete="off"></label><small role="status" id="found"></small>' +
              items
                .map(
                  (i) =>
                    '<div class="option" data-name="' +
                    e([i.name, ...i.aliases].join(' ')) +
                    '">' +
                    rating(i.item_id) +
                    '<div class="reasons"' +
                    (reader[i.item_id] ? '' : ' hidden') +
                    '>' +
                    aspects
                      .map((k) =>
                        select(
                          i.item_id + k,
                          labels[k],
                          ['', 'like', 'dislike'],
                          reader[i.item_id]?.confirmed_aspects?.[k],
                        ),
                      )
                      .join('') +
                    '</div></div>',
                )
                .join('') +
              button('save', '更新比較') +
              button('export', '匯出本機 JSON') +
              button('clear', '清除此領域') +
              button('all', '全部清除') +
              '</details><label>排除推薦目標及同系列 <select id="target"><option value="">一般找人</option>' +
              opts +
              '</select></label>' +
              button('followed', only ? '查看全部' : '只看本領域關注');
            const comparisons = compare({
              domain,
              reader,
              items,
              reviews: rows,
              target,
              owner: user,
            });
            html +=
              '<p>每品牌或系列只算一次，至少五項。七成同向列為相近，三成以下可探索。已排除合作、未揭露與待複核心得。</p>';
            const ranked = ['near', 'explore'].includes(mode);
            const matches = comparisons.filter(
              (r) => (!ranked || r.kind === mode) && (!only || follow.includes(r.author)),
            );
            if (!matches.length) html += '<p>尚無符合條件的比較，可補選或按最新查看。</p>';
            for (const x of matches) {
              const r = x.lead,
                i = rows.indexOf(r);
              html +=
                '<article><strong><a href="#/profiles/' +
                encodeURIComponent(x.author) +
                '">' +
                e(r.handle) +
                ' · 作者頁</a></strong> · ' +
                (x.n < 5
                  ? '共同經驗不足'
                  : (x.n < 10 ? '初步比較 · ' : '') +
                    '共同 ' +
                    x.n +
                    ' 項，' +
                    x.m +
                    ' 項同向，' +
                    (x.n - x.m) +
                    ' 項異向') +
                '<p>' +
                link(board, r) +
                ' · ' +
                labels[r.sentiment] +
                '</p>' +
                button(
                  'follow' + i,
                  follow.includes(x.author) ? '取消關注' : '只關注這位作者的' + labels[domain],
                ) +
                '<details><summary>' +
                e(r.handle) +
                ' 的' +
                labels[domain] +
                '公開心得</summary>' +
                rows
                  .filter((v) => v.author === x.author)
                  .map((v) => '<p>' + link(board, v) + ' · ' + labels[v.disclosure] + '</p>')
                  .join('') +
                button('block' + i, '本領域隱藏作者') +
                '</details>' +
                (x.n < 5
                  ? ''
                  : '<details><summary>比較依據</summary>' +
                    x.evidence
                      .map(
                        (v) =>
                          '<p>' +
                          e(names[v.id]) +
                          ' · 你' +
                          labels[reader[v.id].sentiment] +
                          '，對方' +
                          labels[v.r.sentiment] +
                          ' ' +
                          link(board, v.r) +
                          v.reasons
                            .map(([k, same]) => ' · ' + labels[k] + (same ? '相同' : '不同'))
                            .join('') +
                          '</p>',
                      )
                      .join('') +
                    '</details>') +
                '</article>';
            }
          }
          html += '<h4>全部公開心得</h4>';
          for (const r of [...rows].sort((a, b) => (mode === 'popular' ? b.likes - a.likes : 0)))
            html +=
              '<article>' +
              link(board, r) +
              ' · ' +
              e(r.handle) +
              ' · ' +
              e(names[r.item_id]) +
              ' · ' +
              labels[r.sentiment] +
              ' · ' +
              labels[r.disclosure] +
              (r.pending ? ' · 複核中' : '') +
              button('block' + rows.indexOf(r), '本領域隱藏作者') +
              '</article>';
          root.innerHTML = style + html + '</section>';
          root.querySelector('[data-do="toggle"]')?.setAttribute('aria-pressed', String(enabled));
          if (!rows.length)
            root
              .querySelector('h4')
              .insertAdjacentHTML(
                'afterend',
                '<p>' +
                  (meta.paused
                    ? '配對暫停中，仍可回到討論串閱讀文章。'
                    : '目前沒有公開心得，試著切換領域。') +
                  '</p>',
              );
          if (enabled) {
            for (const i of items) {
              for (const k of aspects)
                $(i.item_id + k).setAttribute('aria-label', names[i.item_id] + ' · ' + labels[k]);
            }
            $('target').value = target;
            $('search').oninput = () => {
              const term = $('search').value.trim().toLocaleLowerCase();
              let count = 0;
              for (const el of root.querySelectorAll('.option')) {
                el.hidden = !el.dataset.name.toLocaleLowerCase().includes(term);
                if (!el.hidden) count++;
              }
              $('found').textContent = term
                ? count
                  ? '找到 ' + count + ' 項'
                  : '找不到相符的項目，請換個名稱或清除搜尋。'
                : '';
            };
          }
        }
        let proposals = [];
        this.events = new AbortController();
        root.addEventListener(
          'input',
          (ev) => {
            if (ev.target.id === 'excerpt') {
              proposals = [];
              $('suggestions').replaceChildren();
            }
          },
          { signal: this.events.signal },
        );
        root.addEventListener(
          'change',
          (ev) => {
            const { id, value } = ev.target;
            const option = ev.target.closest('.option');
            if (option && ev.target.closest('label').parentElement === option) {
              const reasons = option.querySelector('.reasons');
              reasons.hidden = !['like', 'dislike'].includes(value);
              if (reasons.hidden)
                for (const el of reasons.querySelectorAll('select')) el.value = '';
              return;
            }
            if (id === 'domain') {
              domain = value;
              target = '';
              only = false;
              load().then(() => $(id)?.focus());
            } else if (id === 'mode') {
              mode = value;
              load().then(() => $(id)?.focus());
            } else if (id === 'target') {
              target = value;
              load().then(() => $(id)?.focus());
            }
          },
          { signal: this.events.signal },
        );
        root.addEventListener(
          'click',
          async (ev) => {
            const action = ev.target.dataset.do;
            if (!action) return;
            sync();
            if (owner !== user) {
              user = owner;
              reset();
              return;
            }
            const seq = serial;
            const s = state();
            try {
              if (action === 'suggest') {
                try {
                  proposals = suggest($('excerpt').value, meta.model);
                } catch {
                  proposals = [];
                }
                $('suggestions').innerHTML =
                  proposals
                    .map(
                      ([aspect, direction, quote], i) =>
                        '<div>「' +
                        e(quote) +
                        '」 · ' +
                        e(labels[aspect]) +
                        ' · ' +
                        e(labels[direction]) +
                        button('accept-' + i, '採用') +
                        button('reject-' + i, '略過建議') +
                        '</div>',
                    )
                    .join('') || '無法確定，請手動選擇';
                return;
              }
              if (/^(accept|reject)-/.test(action)) {
                const [aspect, direction] = proposals[Number(action.split('-')[1])];
                if (action.startsWith('accept')) $('author' + aspect).value = direction;
                ev.target.parentNode.remove();
                return;
              }
              if (action === 'close') return reset();
              if (action === 'toggle') {
                enabled = !enabled;
                mode = 'latest';
                only = false;
              }
              if (action === 'save')
                for (const { item_id: id } of items) {
                  const sentiment = $(id).value,
                    confirmed_aspects = {};
                  for (const k of ['flavor', 'ambience', 'service', 'story', 'acting'])
                    if ($(id + k)?.value) confirmed_aspects[k] = $(id + k).value;
                  if (['skip', 'none'].includes(sentiment)) delete s.reader[id];
                  else if (
                    JSON.stringify(s.reader[id]?.confirmed_aspects) !==
                      JSON.stringify(confirmed_aspects) ||
                    s.reader[id]?.sentiment !== sentiment
                  )
                    s.reader[id] = { sentiment, confirmed_aspects, at: Date.now() };
                }
              if (action === 'followed') only = !only;
              if (/^follow\d/.test(action)) {
                const a = rows[+action.slice(6)].author;
                s.follow = s.follow.includes(a)
                  ? s.follow.filter((v) => v !== a)
                  : [...s.follow, a];
              }
              if (action.startsWith('block')) {
                const author = rows[+action.slice(5)].author;
                s.blocked.push(author);
                s.follow = s.follow.filter((v) => v !== author);
              }
              if (action === 'clear' || action === 'all') {
                if (!confirm('清除後無法復原，確定清除？')) return;
                if (action === 'all') store = {};
                else delete store[domain];
                target = '';
                only = false;
                for (const panel of panels) {
                  if (panel !== this) panel.clearTaste(action === 'all' ? null : domain);
                }
              }
              if (action === 'export') {
                const a = document.createElement('a');
                a.href = URL.createObjectURL(
                  new Blob([JSON.stringify(store)], { type: 'application/json' }),
                );
                a.download = 'taste.json';
                a.click();
                setTimeout(() => URL.revokeObjectURL(a.href), 1000);
                return;
              }
              if (action === 'publish') {
                const confirmed_aspects = {};
                for (const k of ['flavor', 'ambience', 'service', 'story', 'acting'])
                  if ($('author' + k)?.value) confirmed_aspects[k] = $('author' + k).value;
                const body = {
                  domain,
                  item_id: $('item').value,
                  experienced: $('tried').checked,
                  sentiment: $('opinion').value,
                  disclosure: $('relation').value,
                  confirmed_aspects,
                  matching_opt_in: true,
                };
                if (!body.sentiment) throw Error('請確認感受');
                if (
                  !confirm(
                    [
                      '確認公開這篇心得的配對資料？',
                      labels[domain] + ' · ' + $('item').selectedOptions[0].textContent,
                      (body.experienced ? '親身體驗' : '非親身體驗') +
                        ' · ' +
                        labels[body.sentiment],
                      '利益關係 · ' + labels[body.disclosure],
                      ...Object.entries(confirmed_aspects).map(
                        ([k, v]) => labels[k] + ' · ' + labels[v],
                      ),
                      '這些資料會隨文章公開。你可以隨時撤銷配對授權並保留文章。',
                    ].join('\n'),
                  )
                )
                  return;
                await api(resource, 'PUT', body);
              }
              if (action === 'withdraw') {
                if (!confirm('撤銷配對授權？心得將不再參與配對，原文章會保留。')) return;
                await api(resource, 'DELETE', {});
              }
              if (['report', 'appeal', 'hold', 'release'].includes(action))
                await api('moderation/' + encodeURIComponent(post), 'POST', {
                  action,
                  reason: $('reason').value,
                });
              if (seq === serial) {
                await load();
                if (seq + 1 !== serial) return;
                const message = {
                  save: '已更新比較。',
                  clear: '已清除此領域的偏好。',
                  all: '已清除全部偏好。',
                  publish: '已公開配對資料。',
                  withdraw: '已撤銷配對授權，原文章已保留。',
                }[action];
                if (message && $('status')) $('status').textContent = message;
                const dest =
                  action === 'save'
                    ? root.querySelector('article, h4')
                    : root.querySelector('[data-do="' + action + '"]');
                if (dest && action === 'save') dest.tabIndex = -1;
                (dest ?? root.querySelector('[data-do=toggle]'))?.focus();
              }
            } catch (err) {
              if (seq !== serial) return;
              if ($('status')) $('status').textContent = err.message;
            }
          },
          { signal: this.events.signal },
        );
        this.clearTaste = (scope) => {
          if (scope === null || scope === domain) reset();
        };
        panels.add(this);
        this.unsubscribe = session.onAccountChange(() => {
          if (user !== owner) {
            user = owner;
            reset();
          }
        });
        this.invalidate = (event) => {
          if (event.type === 'offline' || document.hidden || !navigator.onLine) reset();
        };
        document.addEventListener('visibilitychange', this.invalidate);
        window.addEventListener('offline', this.invalidate);
        api(resource)
          .then(() => {
            if (serial === 0) reset();
          })
          .catch(() => {});
      }
      disconnectedCallback() {
        panels.delete(this);
        this.clearTaste?.(null);
        this.clearTaste = undefined;
        this.shadowRoot?.replaceChildren();
        this.events?.abort();
        this.unsubscribe?.();
        document.removeEventListener('visibilitychange', this.invalidate);
        window.removeEventListener('offline', this.invalidate);
        sync();
      }
    },
  );
}
