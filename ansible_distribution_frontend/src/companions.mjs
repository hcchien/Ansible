// Nothing is sent until the visitor opens this activity or confirms an action.
const domains = { food: '美食聚餐', film: '電影同好會' };
const notice =
  '看板公開顯示帳號和參加意願。只有主辦人確認後才成行。請勿留下聯絡方式或精確位置。品味與見證都不保證見面安全。';
function node(tag, text) {
  const el = document.createElement(tag);
  if (text) el.textContent = text;
  return el;
}
function button(label, action) {
  const b = node('button', label);
  b.type = 'button';
  b.className = 'button';
  b.onclick = action;
  return b;
}
export function registerCompanions(session, boards) {
  customElements.define(
    'elix-companions',
    class extends HTMLElement {
      generation = 0;
      hiddenAuthors = new Set();
      async connectedCallback() {
        const seq = ++this.generation;
        const id = this.getAttribute('board'),
          post = this.getAttribute('thread');
        const b = (await boards()).find(
          (v) => v.companions === true && [v.id, v.board_id].includes(id),
        );
        if (
          !this.isConnected ||
          seq !== this.generation ||
          !b ||
          !/^[\w-]+$/.test(b.id) ||
          !post ||
          /[/?#]/.test(post) ||
          ['.', '..'].includes(post)
        )
          return;
        this.path = '/api/v3/boards/' + b.id + '/companions/' + encodeURIComponent(post);
        this.off = session.onAccountChange(() => {
          this.hiddenAuthors.clear();
          this.close();
        });
        this.close();
      }
      disconnectedCallback() {
        this.off?.();
        this.generation++;
        clearTimeout(this.timer);
        this.replaceChildren();
        this.hiddenAuthors.clear();
      }
      close() {
        this.generation++;
        clearTimeout(this.timer);
        this.replaceChildren(button('公開找伴', () => this.load()));
      }
      async load(body) {
        const seq = ++this.generation;
        const user = session.getState().viewModel.subjectDid;
        clearTimeout(this.timer);
        this.replaceChildren(node('p', '處理中…'));
        const request = async (payload) => {
          const r = await fetch(this.path, {
            method: payload ? 'POST' : 'GET',
            cache: 'no-store',
            credentials: payload ? 'same-origin' : 'omit',
            redirect: 'error',
            headers: payload ? { 'content-type': 'application/json' } : {},
            body: payload ? JSON.stringify(payload) : undefined,
          });
          if (!r.ok)
            throw Error(
              {
                401: '請先登入',
                403: '權限不足或活動已暫停',
                409: '活動已更新，請重新確認',
                422: '請確認日期在未來 90 天內',
              }[r.status] || '活動暫時無法讀取',
            );
          return r.json();
        };
        try {
          if (body) await request(body);
          const data = await request();
          if (seq !== this.generation || user !== session.getState().viewModel.subjectDid) return;
          this.render(user, data, body?.action === 'report');
        } catch (e) {
          if (seq === this.generation)
            this.replaceChildren(
              node('p', e.message),
              button('重新讀取', () => this.load()),
              button('收合', () => this.close()),
            );
        }
      }
      render(user, { event, author, version, revision, paused, now }, reported) {
        const host = user === author;
        const view = node('section');
        view.setAttribute('aria-label', '公開找伴');
        this.replaceChildren(view);
        view.append(
          button('收合', () => this.close()),
          button('更新活動', () => this.load()),
          node('p', notice),
        );
        if (reported) view.append(node('p', '已送交板主審查'));
        if (paused) view.append(node('p', '暫停招募，仍可退出或取消。'));
        const act = (action, label, fields = {}, preview = '') =>
          button(label, () => {
            if (user !== session.getState().viewModel.subjectDid) return this.close();
            if (action === 'invite' && !view.querySelector('input[type=date]').reportValidity())
              return;
            const values = typeof fields === 'function' ? fields() : fields;
            const detail =
              action === 'invite'
                ? [domains[values.domain], values.area, values.day, values.period].join(' · ')
                : preview;
            if (
              confirm(
                [label, detail, action === 'report' ? '僅交由板主審查' : notice]
                  .filter(Boolean)
                  .join('\n'),
              )
            )
              this.load({ revision, version, action, consent: true, ...values });
          });
        if (!event) {
          if (!host || paused) {
            view.append(node('p', '目前沒有邀約。'));
            return;
          }
          const select = (label, options) => {
            const el = node('select');
            for (const [value, text] of Object.entries(options)) el.add(new Option(text, value));
            const wrap = node('label', label);
            wrap.append(el);
            view.append(wrap);
            return el;
          };
          const domain = select('活動', domains),
            area = select(
              '地區',
              Object.fromEntries(['北部', '中部', '南部', '東部', '離島'].map((x) => [x, x])),
            );
          const day = node('input');
          day.type = 'date';
          day.required = true;
          const wrap = node('label', '日期（台灣時間）');
          wrap.append(day);
          view.append(wrap);
          const period = select('時段', { 上午: '上午', 下午: '下午', 晚上: '晚上' });
          view.append(
            act('invite', '預覽並公開邀約', () => ({
              domain: domain.value,
              area: area.value,
              day: day.value,
              period: period.value,
            })),
          );
          return;
        }
        const remaining = (event.until - now) * 1000;
        if (!(remaining > 0)) {
          view.append(node('p', '活動已結束'));
          return;
        }
        this.timer = setTimeout(() => this.load(), Math.min(remaining, 2147483647));
        const description = [
          domains[event.domain],
          event.day,
          event.period,
          event.area,
          '台灣時間',
        ].join(' · ');
        const mine = event.members[user];
        if (mine) view.append(act('leave', '退出活動', {}, description));
        if (host) view.append(act('cancel', '取消活動', {}, description));
        if (this.hiddenAuthors.has(author)) {
          view.append(node('p', '已在此頁隱藏主辦人'));
          return;
        }
        view.append(node('h3', description));
        if (!user) view.append(node('p', '登入後可表達意願。'));
        if (user && !host && !mine && !paused)
          view.append(act('join', '公開表達參加意願', {}, description));
        for (const [target, m] of Object.entries(event.members)) {
          if (this.hiddenAuthors.has(target)) continue;
          const row = node('p', m.handle + ' · ' + (m.confirmed ? '雙方已確認' : '等待主辦人確認'));
          if (host) {
            if (!paused && !m.confirmed)
              row.append(act('confirm', '確認參加', { target }, m.handle + ' · ' + description));
            row.append(act('remove', '移除並封鎖本場參與者', { target }, m.handle));
          }
          if (target !== user)
            row.append(
              button('此頁隱藏參與者', () => {
                this.hiddenAuthors.add(target);
                this.load();
              }),
            );
          view.append(row);
        }
        if (user) view.append(act('report', '檢舉活動騷擾'));
        if (!host)
          view.append(
            button('此頁隱藏主辦人', () => {
              this.hiddenAuthors.add(author);
              this.load();
            }),
          );
      }
    },
  );
}
