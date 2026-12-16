import {
  createV3DraftHandoff,
  pollV3DraftHandoff,
  cancelV3DraftHandoff,
} from './v3_verification_client.mjs';
import { renderQrCodeSvg } from './qr_code.mjs';
import { getCurrentLocale } from './web_i18n.mjs';

export function registerDraftHandoff(session, apiBaseUrl) {
  let active;
  const owner = () => session.getState().viewModel.subjectDid;
  session.onAccountChange(() => {
    if (active && owner() !== active.did) active.close();
  });
  document.addEventListener('click', (event) => {
    const button = event.target.closest?.('[data-stage-public]');
    if (!button || active || !owner()) return;
    const { board, thread, tier } = button.dataset;
    const copy = (zh, en) => (getCurrentLocale().startsWith('zh') ? zh : en);
    const dialog = document.createElement('dialog');
    dialog.className = 'handoff';
    dialog.setAttribute('aria-labelledby', 'handoff-title');
    const did = owner();
    let timer,
      id,
      expires,
      busy = false;
    function close() {
      if (active?.close !== close) return;
      active = null;
      clearTimeout(timer);
      dialog.close();
      dialog.remove();
      button.focus();
    }
    active = { did, close };
    const current = () => active?.close === close && owner() === did;
    const add = (tag, text) => {
      const node = document.createElement(tag);
      node.textContent = text;
      dialog.append(node);
      return node;
    };
    add('h2', copy('手機驗證後公開發布', 'Verify on your phone to publish')).id = 'handoff-title';
    add('p', copy('公開看板', 'Public board') + ' · ' + button.dataset.title + ' · Lv.' + tier);
    function field(tag, name, length) {
      const label = add('label', name);
      const input = document.createElement(tag);
      input.maxLength = length;
      label.append(input);
      return input;
    }
    const title = thread ? null : field('input', copy('標題', 'Title'), 160);
    const body = field('textarea', copy('公開內容', 'Public text'), 5000);
    const note = add(
      'p',
      copy(
        '送出後，伺服器暫存 15 分鐘。以同一帳號掃碼並完成驗證後，Elix 將代簽並自動發布。取消、發布或到期後清除暫存。',
        'The server will hold this draft for 15 minutes. After verification with the same account, Elix signs and publishes it automatically. Staging ends on cancellation, publication or expiry.',
      ),
    );
    const status = add('p', '');
    status.setAttribute('role', 'status');
    const create = add('button', copy('同意暫存並產生 QR Code', 'Agree and create QR code'));
    const cancel = add('button', copy('取消', 'Cancel'));
    function finish(message) {
      clearTimeout(timer);
      id = null;
      note.replaceChildren();
      status.textContent = message;
      cancel.textContent = copy('關閉', 'Close');
      create.hidden = true;
    }
    async function poll() {
      if (!current() || !id) return;
      if (Date.now() >= expires)
        return finish(
          copy(
            '暫存期限已過，請查看看板確認發布狀態。',
            'Time expired. Check the board for publication.',
          ),
        );
      try {
        const data = await pollV3DraftHandoff({ apiBaseUrl, handoffId: id });
        if (!current() || !id) return;
        if (data.status === 'published') return finish(copy('已發布。', 'Published.'));
        if (data.status === 'expired') return finish(copy('草稿已過期。', 'Draft expired.'));
        status.textContent =
          copy('請使用同一帳號的手機掃碼。', 'Scan with a phone signed into the same account.') +
          ' ' +
          new Date(expires).toLocaleTimeString();
      } catch {
        status.textContent = copy('無法確認狀態，正在重試。', 'Status unavailable. Retrying.');
      }
      if (current() && id) timer = setTimeout(poll, 3000);
    }
    create.onclick = async () => {
      if (!current() || busy || id) return;
      if (!body.value.trim() || (title && !title.value.trim())) {
        status.textContent = copy('請填妥所有欄位。', 'Fill in all fields.');
        return;
      }
      busy = create.disabled = cancel.disabled = true;
      body.readOnly = true;
      if (title) title.readOnly = true;
      try {
        const data = await createV3DraftHandoff({
          apiBaseUrl,
          boardId: board,
          entityType: thread ? 'post' : 'thread',
          requiredTier: Number(tier),
          stagingDisclosed: true,
          payload: {
            visibility: 'public',
            content: body.value.trim(),
            ...(thread ? { threadId: thread } : { title: title.value.trim() }),
          },
        });
        if (!current()) return;
        const expiry = Date.parse(data.expires_at);
        if (!/^dh_[A-Za-z0-9_-]{22}$/.test(data.handoff_id) || !Number.isFinite(expiry))
          throw Error();
        id = data.handoff_id;
        expires = expiry;
        note.innerHTML = renderQrCodeSvg(`elix://verify-handoff?handoff_id=${id}&tier=${tier}`, {
          ariaLabel: copy('驗證草稿', 'Verify draft'),
        });
        create.hidden = true;
        cancel.textContent = copy('撤銷暫存', 'Cancel staging');
        void poll();
      } catch {
        status.textContent = copy(
          '暫存未確認。請勿掃描先前的代碼。',
          'Staging unconfirmed. Do not scan earlier codes.',
        );
        body.readOnly = false;
        if (title) title.readOnly = false;
      } finally {
        busy = cancel.disabled = create.disabled = false;
      }
    };
    cancel.onclick = async () => {
      if (busy) return;
      if (!id) return close();
      busy = cancel.disabled = true;
      try {
        const result = await cancelV3DraftHandoff({ apiBaseUrl, handoffId: id });
        if (result.deleted !== true && result.error !== 'draft_not_found') throw Error();
        close();
      } catch {
        status.textContent = copy(
          '撤銷未確認，請檢查發布狀態或重試。',
          'Cancellation unconfirmed. Check the board or retry.',
        );
      } finally {
        busy = cancel.disabled = false;
      }
    };
    dialog.oncancel = (e) => {
      e.preventDefault();
      cancel.click();
    };
    document.body.append(dialog);
    dialog.showModal();
  });
}
