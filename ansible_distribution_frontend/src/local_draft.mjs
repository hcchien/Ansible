import { fetchV3CurrentAccount, writeV3Content } from './v3_hosted_auth_client.mjs';
import { renderQrCodeSvg } from './qr_code.mjs';
import { getCurrentLocale } from './web_i18n.mjs';

export function registerLocalDraft(session, relayBaseUrl) {
  let active;
  const owner = () => session.getState().viewModel.subjectDid;
  session.onAccountChange(() => {
    if (active && owner() !== active.did) active.close();
  });
  document.addEventListener('click', (event) => {
    const button = event.target.closest?.('[data-local-draft]');
    if (!button || active || !owner()) return;
    const { board, thread, tier } = button.dataset;
    if (!board || !['1', '2'].includes(tier)) return;
    const copy = (zh, en) => (getCurrentLocale().startsWith('zh') ? zh : en);
    const dialog = document.createElement('dialog');
    dialog.className = 'local-draft';
    dialog.setAttribute('aria-labelledby', 'local-draft-title');
    const did = owner();
    let busy = false;
    const entityId = 'e_' + crypto.randomUUID();
    const warn = (e) => {
      if (body.value || title?.value) {
        e.preventDefault();
        e.returnValue = '';
      }
    };
    function close() {
      if (active?.close !== close) return;
      active = null;
      window.removeEventListener('beforeunload', warn);
      window.removeEventListener('pagehide', close);
      body.value = '';
      if (title) title.value = '';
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
    add('h2', copy('在此裝置編輯草稿', 'Draft on this device')).id = 'local-draft-title';
    add('p', copy('公開看板', 'Public board') + ' · ' + button.dataset.title + ' · Lv.' + tier);
    function field(tag, name, length) {
      const label = add('label', name);
      const input = document.createElement(tag);
      input.autocomplete = 'off';
      input.maxLength = length;
      label.append(input);
      return input;
    }
    const title = thread ? null : field('input', copy('標題', 'Title'), 160);
    const body = field('textarea', copy('公開內容', 'Public text'), 5000);
    add(
      'p',
      copy(
        '這份驗證對話框的草稿目前留在此頁（若你的帳號已選擇開啟端對端加密草稿同步，一般編輯器草稿會加密後同步至帳號）。請用同一帳號在手機掃碼驗證，再回此頁確認；若掃碼無法開啟，請從 App 的帳號頁完成驗證。只有按下「公開發布」後，Elix 才會代簽並公開內容。',
        'The draft in this verification dialog stays on this page (when you opt in to end-to-end encrypted draft sync for your account, regular composer drafts are encrypted before syncing to your account). Scan with the same account on your phone, then return here; if scanning fails, verify from the account page in the app. Elix signs and publishes only when you select Publish publicly.',
      ),
    );
    const qr = add('div', '');
    qr.innerHTML = renderQrCodeSvg(`elix://verify-account?tier=${tier}`, {
      ariaLabel: copy('手機驗證帳號', 'Verify account on phone'),
    });
    const status = add('p', '');
    status.setAttribute('role', 'status');
    const check = add('button', copy('我已驗證，重新檢查資格', 'Check verification'));
    const publish = add('button', copy('公開發布', 'Publish publicly'));
    publish.hidden = true;
    const cancel = add('button', copy('取消', 'Cancel'));
    const lock = (value) => {
      busy = check.disabled = publish.disabled = cancel.disabled = body.readOnly = value;
      if (title) title.readOnly = value;
    };
    const freshFetch = (url, opts) =>
      fetch(url, {
        ...opts,
        cache: 'no-store',
        redirect: 'error',
        signal: AbortSignal.timeout(15000),
      });
    check.onclick = async () => {
      if (busy || !current()) return;
      lock(true);
      try {
        const me = await fetchV3CurrentAccount({ relayBaseUrl, fetchImpl: freshFetch });
        if (!current()) return;
        const account = me?.account ?? me;
        if (account?.did !== did) {
          close();
          return;
        }
        if (![1, 2].includes(account.trust_tier) || account.trust_tier < Number(tier)) {
          status.textContent = copy(
            '尚未符合等級，請確認手機使用相同帳號後重試。',
            'Level not met. Check the account on your phone and retry.',
          );
          return;
        }
        qr.hidden = check.hidden = true;
        publish.hidden = false;
        status.textContent = copy(
          '等級已確認，請檢查上方內容再發布。',
          'Level verified. Review the text above before publishing.',
        );
      } catch {
        status.textContent = copy('無法確認資格，請重試。', 'Could not verify your level. Retry.');
      } finally {
        lock(false);
      }
    };
    publish.onclick = async () => {
      if (busy || publish.hidden || !current()) return;
      if (!body.value.trim() || (title && !title.value.trim())) {
        status.textContent = copy('請填妥所有欄位。', 'Fill in all fields.');
        return;
      }
      lock(true);
      try {
        const me = await fetchV3CurrentAccount({ relayBaseUrl, fetchImpl: freshFetch });
        if (!current()) return;
        if ((me?.account ?? me)?.did !== did) {
          close();
          return;
        }
        const receipt = await writeV3Content({
          relayBaseUrl,
          entityId,
          expectedAuthorDid: did,
          entityType: thread ? 'post' : 'thread',
          fetchImpl: freshFetch,
          payload: {
            boardId: board,
            visibility: 'public',
            content: body.value.trim(),
            ...(thread ? { threadId: thread } : { title: title.value.trim() }),
          },
        });
        if (!current()) return;
        if (
          receipt?.accepted !== true ||
          receipt.entity_id !== entityId ||
          receipt.author_did !== did
        )
          throw Error();
        body.value = '';
        if (title) title.value = '';
        dialog.replaceChildren();
        add('h2', copy('已公開發布', 'Published')).id = 'local-draft-title';
        const link = add('a', copy('查看討論串', 'View thread'));
        link.href =
          '#/boards/' +
          encodeURIComponent(board) +
          '/threads/' +
          encodeURIComponent(thread || entityId);
        link.onclick = close;
        add('button', copy('關閉', 'Close')).onclick = close;
        dialog.oncancel = close;
        link.focus();
      } catch (error) {
        if (error.code === 'account_changed') return close();
        if (error.status === 403) {
          qr.hidden = check.hidden = false;
          publish.hidden = true;
          status.textContent = copy(
            '目前未符合看板資格，請確認板規與帳號。',
            'Check the board requirements and your account.',
          );
        } else
          status.textContent = copy(
            '無法確認發布結果。請先查看看板，再決定是否重試。',
            'Publication unconfirmed. Check the board before retrying.',
          );
      } finally {
        lock(false);
      }
    };
    cancel.onclick = () => {
      if (
        !busy &&
        (!(body.value || title?.value) ||
          confirm(copy('放棄這份未發布的草稿？', 'Discard this unpublished draft?')))
      )
        close();
    };
    dialog.oncancel = (e) => {
      e.preventDefault();
      cancel.click();
    };
    window.addEventListener('beforeunload', warn);
    window.addEventListener('pagehide', close);
    document.body.append(dialog);
    dialog.showModal();
  });
}
