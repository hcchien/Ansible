import { loadReportDialog } from './report_dialog_chunk.mjs';
import { getCurrentLocale } from './web_i18n.mjs';

export function createLazyReportDialog(options, load = loadReportDialog) {
  const { root, windowLike = globalThis.window, getSession } = options;
  const doc = root?.ownerDocument;
  let instance = null;
  let loaded = null;
  let loading = null;
  let pending = null;
  let failures = 0;
  let attempts = 0;

  const account = () => {
    const session = getSession();
    return session?.authenticated ? String(session.subjectDid ?? session.did ?? '') : null;
  };
  const route = () => options.route ? options.route() : (windowLike?.location?.hash ?? '');
  const copy = (zh, en) => getCurrentLocale().startsWith('zh') ? zh : en;

  function applyTheme(element) {
    element.dataset.theme = root?.querySelector?.('.forum-shell')?.dataset?.theme ?? 'auto';
  }

  function clearPending(restoreFocus = false) {
    const old = pending;
    if (!old) return;
    pending = null;
    if (old.dialog) {
      if (old.dialog.open && typeof old.dialog.close === 'function') old.dialog.close();
      old.dialog.remove();
    }
    if (restoreFocus) {
      const d = old.snapshot.dataset;
      const trigger = Array.from(root?.querySelectorAll?.('[data-action="open-report"]') ?? []).find(el =>
        el.dataset.targetKind === d.targetKind && el.dataset.targetRef === d.targetRef &&
        (el.dataset.boardId ?? '') === (d.boardId ?? ''));
      (trigger ?? (old.element.isConnected ? old.element : null))?.focus?.({ preventScroll: true });
    }
  }

  function valid(p) {
    if (pending !== p) return false;
    if (p.account !== account() || p.route !== route()) {
      clearPending(false);
      return false;
    }
    return true;
  }

  function getModule(retry = false) {
    if (loaded) return Promise.resolve(loaded);
    if (loading) return loading;
    const attempt = retry || failures ? ++attempts : 0;
    loading = Promise.resolve().then(() => load(attempt)).then(mod => {
      if (typeof mod?.createReportDialog !== 'function') throw new Error('Report dialog module unavailable');
      loaded = mod;
      failures = 0;
      return mod;
    }).catch(error => {
      failures++;
      throw error;
    }).finally(() => {
      loading = null;
    });
    return loading;
  }

  function renderPending(p, failed) {
    if (!p.dialog) {
      if (!doc?.body || !doc.createElement) return;
      const dialog = doc.createElement('dialog');
      dialog.className = 'forum-shell report-dialog';
      dialog.setAttribute('data-report-loading', '');
      dialog.setAttribute('aria-labelledby', 'report-loading-title');
      dialog.tabIndex = -1;
      dialog.addEventListener('cancel', event => {
        event.preventDefault();
        if (pending === p) clearPending(true);
      });
      p.dialog = dialog;
      doc.body.append(dialog);
    }
    const dialog = p.dialog;
    applyTheme(dialog);
    dialog.setAttribute('aria-busy', failed ? 'false' : 'true');

    const make = (tag, text, cls) => {
      const el = doc.createElement(tag);
      if (text) el.textContent = text;
      if (cls) el.className = cls;
      return el;
    };
    const button = (text, action, cls = 'secondary-action') => {
      const el = make('button', text, cls);
      el.type = 'button';
      el.setAttribute('data-report-loading-action', action);
      el.addEventListener('click', () => {
        if (!valid(p)) return;
        if (action === 'retry') void start(p, true);
        else if (action === 'reload') windowLike?.location?.reload();
        else clearPending(true);
      });
      return el;
    };

    const content = make('div', '', 'report-dialog-content');
    const header = make('header', '', 'report-dialog-header');
    const title = make('h2', copy('檢舉', 'Report'));
    title.id = 'report-loading-title';
    header.append(title);
    const body = make('div', '', 'report-dialog-body');
    const message = make('p', failed
      ? copy('無法載入檢舉對話框。網站可能已更新，或網路連線中斷。請重試；若仍無法載入，請先儲存未送出的內容，再重新載入頁面。',
        'Could not load the report dialog. The site may have been updated, or the network connection may have been interrupted. Try again. If it still fails, save any unsent content before reloading the page.')
      : copy('正在載入檢舉對話框…', 'Loading report dialog…'));
    message.setAttribute('role', failed ? 'alert' : 'status');
    message.setAttribute('aria-live', failed ? 'assertive' : 'polite');
    body.append(message);
    const footer = make('footer', '', 'report-dialog-footer');
    footer.append(button(copy('取消', 'Cancel'), 'cancel'));
    let retry;
    if (failed) {
      footer.append(button(copy('重新載入頁面', 'Reload page'), 'reload'));
      retry = button(copy('重試', 'Retry'), 'retry', 'primary-action');
      footer.append(retry);
    }
    content.append(header, body, footer);
    dialog.replaceChildren(content);
    if (!dialog.open) {
      if (typeof dialog.showModal === 'function') dialog.showModal();
      else dialog.setAttribute('open', '');
    }
    (retry ?? dialog).focus?.({ preventScroll: true });
  }

  async function start(p, retry = false) {
    if (!valid(p) || p.busy) return;
    p.busy = true;
    renderPending(p, false);
    try {
      const mod = await getModule(retry);
      if (!valid(p)) return;
      if (!instance) instance = mod.createReportDialog(options);
      clearPending(false);
      instance.sync();
      instance.openFrom(p.snapshot);
    } catch (error) {
      if (!valid(p)) return;
      p.busy = false;
      renderPending(p, true);
    }
  }

  return {
    openFrom(element) {
      if (instance) {
        instance.sync();
        return instance.openFrom(element);
      }
      if (loaded) {
        instance = loaded.createReportDialog(options);
        instance.sync();
        return instance.openFrom(element);
      }
      if (pending) {
        if (valid(pending)) return;
      }
      const menu = element.closest?.('details');
      if (menu) menu.open = false;
      pending = {
        element,
        snapshot: { dataset: { ...element.dataset }, closest: () => null },
        account: account(),
        route: route(),
        dialog: null,
        busy: false,
      };
      return start(pending);
    },
    sync() {
      if (pending) {
        if (valid(pending) && pending.dialog) applyTheme(pending.dialog);
      }
      instance?.sync();
    },
    finishLoginRoute() { instance?.finishLoginRoute(); },
    reset() {
      clearPending(false);
      instance?.reset();
    },
    destroy() {
      clearPending(false);
      instance?.destroy();
      instance = null;
    },
    isPendingLogin() { return instance?.isPendingLogin() ?? false; },
  };
}
