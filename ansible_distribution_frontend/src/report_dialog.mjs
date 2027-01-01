import { escapeHtml as e } from './forum_shell_renderer.mjs';
import { reportSignalLabel } from './report_signals.mjs';

import { reasonCodeLabel, targetKindLabel } from './forum_ui_text.mjs';
import { t } from './web_i18n.mjs';
import { normalizeFrontendError } from './error_taxonomy.mjs';
import {
  AUTOMATED, MISINFO, REPORT_SIGNALS,
  buildReportRequest, noteLimit, parseReportRetryAfter,
  reportLength, reportGroups, validateReportInput, expectedReportReviewer, setReportSubmitGuard,
} from './report_client.mjs';

export { reportSignalLabel };

const r = (key, params) => t('report.u3.' + key, params);
export function reportAccount(session) {
  return session?.authenticated ? String(session.subjectDid ?? session.did ?? '') : null;
}

const modeIndex = (s) => (s.account ? 1 : 0);
const mode = (s) => s.modes[modeIndex(s)];
const targetOf = (s) => ({ ...s.target, accountEntry: s.account || s.target.kind === 'profile' });
const hasDetails = (d) => Boolean(d && (d.note.trim() || d.sourceUrl.trim() || d.signals.length));
const sameTarget = (a, b) => Boolean(a && b && a.kind === b.kind && a.ref === b.ref && a.boardId === b.boardId);

function draftOf(s, code = mode(s).selected) {
  const m = mode(s);
  if (!code) return { note: '', sourceUrl: '', signals: [] };
  m.drafts[code] ??= { note: '', sourceUrl: '', signals: [] };
  return m.drafts[code];
}

function submissionId() {
  if (globalThis.crypto?.randomUUID) return globalThis.crypto.randomUUID();
  return Array.from(globalThis.crypto.getRandomValues(new Uint8Array(16)),
    (b) => b.toString(16).padStart(2, '0')).join('');
}

function reviewerOf(receipt) {
  return ['platform', 'board'].includes(receipt?.reviewer) ? receipt.reviewer : 'unknown';
}

function classify(error) {
  const code = error?.code ?? error?.message;
  const n = normalizeFrontendError(error);
  const status = error?.status ?? n?.status;
  if (status === 422 && code === 'invalid_source_url') {
    return { kind: 'fields', fields: { sourceUrl: true }, messages: { sourceUrl: 'misinfo.url.error' } };
  }
  if (status === 422 && code === 'invalid_signals') {
    return { kind: 'fields', fields: { signals: true }, messages: { signals: 'error.signals' } };
  }
  if (code === 'legacy_report_details_too_long') return { kind: 'legacyTooLong' };
  if (code === 'platform_report_unavailable') return { kind: 'unavailable' };
  if (status === 401 || (!status && n?.type === 'unauthenticated') || n?.type === 'session_expired') return { kind: 'auth' };
  if (status === 404 || status === 410 || code === 'unknown_target' || code === 'content_not_found') return { kind: 'gone' };
  if (status === 429 || code === 'report_rate_limited' || code === 'rate_limited' || n?.type === 'rate_limited') {
    return { kind: 'limit', retryAfterMs: parseReportRetryAfter(error) };
  }
  if (code === 'cannot_report_self') return { kind: 'self' };
  if (code === 'invalid_origin') return { kind: 'origin' };
  if (status === 422 || status === 400 || (!status && n?.type === 'invalid_request')) {
    const body = error?.body ?? {};
    const fields = {};
    const serverFields = body.errors ?? body.fields ?? error?.detail?.fields;
    const map = { note: 'note', source_url: 'sourceUrl', sourceUrl: 'sourceUrl', signals: 'signals', reason_code: 'reason' };
    if (serverFields && typeof serverFields === 'object') {
      for (const key of Object.keys(serverFields)) if (map[key]) fields[map[key]] = true;
    }
    const single = body.field ?? error?.detail?.field;
    if (map[single]) fields[map[single]] = true;
    if (['note_required', 'invalid_note', 'note_too_long'].includes(code)) fields.note = true;
    if (code === 'invalid_source_url') fields.sourceUrl = true;
    if (code === 'invalid_signals') fields.signals = true;
    if (Object.keys(fields).length && !fields.reason) return { kind: 'fields', fields };
    if (fields.reason || code === 'invalid_reason_code' || code === 'unsupported_reason_code') return { kind: 'category' };
    return { kind: 'invalid' };
  }
  return { kind: 'unknown' };
}

// U3: platform reviews usually happen within a week; no individual replies.
export const REPORT_COMPLETION_COPY_KEYS = Object.freeze({
  title: 'report.u3.success.title',
  platform: 'report.u3.success.platform',
  board: 'report.u3.success.board',
  unknown: 'report.u3.success.unknown',
  timeline: 'report.u3.success.timeline',
  receipt: 'report.u3.success.feedback',
  duplicate: 'report.u3.success.feedback',
});
const completionCopy = (key) => t(REPORT_COMPLETION_COPY_KEYS[key]);
function completionFeedback(reviewer, duplicate = false) {
  return [
    ...(reviewer === 'platform' ? [completionCopy('timeline')] : []),
    completionCopy(duplicate ? 'duplicate' : 'receipt'),
  ];
}

export function createReportDialog({
  root, windowLike = globalThis.window, getSession, submit, requestLogin,
  notify = () => {}, route = () => windowLike?.location?.hash ?? '',
  timeoutMs = 20000,
}) {
  const doc = root?.ownerDocument;
  let s = null;
  let dialog = null;
  let content = null;
  let live = null;
  let returnBar = null;
  let toast = null;
  let pendingLogin = null;
  let retained = null;
  let limitUntil = 0;
  let limitOwner = null;
  let countdown = null;
  let media = null;
  let epoch = 0;
  let arrowSelecting = false;
  const inFlight = new Set();

  const narrow = () => Boolean(media?.matches);
  const currentAccount = () => reportAccount(getSession());
  const limited = () => s && limitOwner === s.owner && limitUntil > Date.now();
  const lockKey = (state, code) => JSON.stringify([
    state.owner, state.target.boardId, state.target.kind, state.target.ref, code,
  ]);

  function button(command, label, options = {}) {
    const { primary = false, disabled = false, value = '', type = 'button', cls = '' } = options;
    return '<button type="' + type + '" class="' + (cls || (primary ? 'primary-action' : 'secondary-action')) +
      '" data-report-command="' + command + '" data-value="' + e(value) +
      '" data-rfocus="cmd-' + command + '-' + e(value) + '"' + (disabled ? ' disabled' : '') + '>' +
      e(label) + '</button>';
  }

  function applyTheme(element) {
    const theme = root?.querySelector?.('.forum-shell')?.dataset?.theme ?? 'auto';
    element.dataset.theme = theme;
  }

  function mount() {
    if (dialog) return true;
    if (!doc?.body || !doc.createElement) return false;
    dialog = doc.createElement('dialog');
    dialog.className = 'forum-shell report-dialog';
    dialog.setAttribute('aria-labelledby', 'report-dialog-title');
    dialog.tabIndex = -1;
    content = doc.createElement('div');
    content.className = 'report-dialog-content';
    live = doc.createElement('p');
    live.className = 'visually-hidden';
    live.setAttribute('aria-live', 'polite');
    live.setAttribute('role', 'status');
    dialog.append(content, live);
    dialog.addEventListener('cancel', (event) => {
      event.preventDefault();
      requestClose();
    });
    dialog.addEventListener('click', onClick);
    dialog.addEventListener('input', onInput);
    dialog.addEventListener('change', onChange);
    dialog.addEventListener('submit', (event) => {
      event.preventDefault();
      void send();
    });
    dialog.addEventListener('keydown', (event) => {
      const el = event.target;
      if (el?.matches?.('[data-report-category]')) {
        arrowSelecting = ['ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight'].includes(event.key);
        if (event.key === 'Enter') {
          event.preventDefault();
          select(el.value, true);
        }
      }
      // Prevent repeated Enter from submitting again.
      if (event.key === 'Enter' && event.repeat && s?.submitting) event.preventDefault();
    });
    dialog.addEventListener('pointerdown', () => { arrowSelecting = false; });
    doc.body.append(dialog);
    media = windowLike?.matchMedia?.('(max-width: 720px)') ?? null;
    media?.addEventListener?.('change', onMedia);
    return true;
  }

  function onMedia() {
    if (!s || !dialog?.open) return;
    if (narrow() && mode(s).selected && mode(s).view === 'form') mode(s).step = 'details';
    render();
  }

  function show() {
    if (!s || !mount()) return;
    returnBar?.remove();
    returnBar = null;
    applyTheme(dialog);
    render();
    if (!dialog.open) {
      if (typeof dialog.showModal === 'function') dialog.showModal();
      else dialog.setAttribute('open', '');
    }
    focus(narrow() || !mode(s).selected ? '[data-report-category]' : '[data-report-input="note"]');
    startCountdown();
  }

  function focus(selector) {
    const el = selector ? dialog?.querySelector(selector) : null;
    (el && !el.disabled ? el : dialog)?.focus?.({ preventScroll: true });
  }

  function hide() {
    if (dialog?.open) {
      if (typeof dialog.close === 'function') dialog.close();
      else dialog.removeAttribute('open');
    }
  }

  function findTrigger(state) {
    return Array.from(root?.querySelectorAll?.('[data-action="open-report"]') ?? []).find((el) => {
      const d = el.dataset;
      return d.targetKind === state.target.kind && d.targetRef === state.target.ref &&
        (d.boardId ?? '') === state.target.boardId;
    });
  }

  function destroyView(restoreFocus = true) {
    const old = s;
    hide();
    if (content) content.innerHTML = '';
    if (live) live.textContent = '';
    returnBar?.remove();
    returnBar = null;
    s = null;
    if (countdown !== null) {
      windowLike?.clearTimeout ? windowLike.clearTimeout(countdown) : clearTimeout(countdown);
      countdown = null;
    }
    if (restoreFocus && old) findTrigger(old)?.focus?.({ preventScroll: true });
  }

  function resetAll() {
    epoch++;
    pendingLogin = null;
    retained = null;
    limitUntil = 0;
    limitOwner = null;
    inFlight.clear();
    toast?.remove();
    toast = null;
    destroyView(false);
  }

  function dirty(state = s) {
    if (!state) return false;
    return state.modes.some((m) =>
      m.view !== 'success' && Object.values(m.drafts).some(hasDetails));
  }

  function requestClose() {
    if (!s) return;
    if (s.confirm) {
      s.confirm = false;
      render();
      focus('[data-report-command="close"]');
      return;
    }
    if (!s.submitting && mode(s).view !== 'gone' && dirty()) {
      s.confirm = true;
      render();
      focus('[data-report-command="keep"]');
      return;
    }
    destroyView();
  }

  function open(target, account = false) {
    if (s) return;
    const owner = currentAccount();
    if (retained && retained.owner === owner && sameTarget(retained.target, target) && retained.account === account) {
      s = retained;
      retained = null;
    } else {
      const fresh = () => ({ selected: null, drafts: {}, errors: {}, failures: {}, duplicates: {}, attempts: {}, view: 'form', step: 'pick', result: null });
      s = {
        target: { ...target },
        owner,
        account: account || target.kind === 'profile',
        modes: [fresh(), fresh()],
        submitting: false,
        confirm: false,
        origin: route(),
      };
    }
    toast?.remove();
    toast = null;
    show();
  }

  function openFrom(element) {
    const d = element.dataset;
    open({
      kind: String(d.targetKind ?? ''),
      ref: String(d.targetRef ?? ''),
      boardId: String(d.boardId ?? ''),
      name: String(d.reportName ?? ''),
      preview: String(d.reportPreview ?? ''),
      anonymous: d.reportAnonymous === 'true',
      context: d.reportContext === 'true',
    ...(!d.reportAnonymous && d.reportAuthor ? { authorDid: String(d.reportAuthor) } : {}),
    }, d.reportAccount === 'true');
    const menu = element.closest?.('details');
    if (menu) menu.open = false;
  }

  function select(code, advance = true) {
    if (!s || s.submitting || s.confirm) return;
    const m = mode(s);
    if (!reportGroups(targetOf(s)).some(([, codes]) => codes.includes(code))) return;
    m.selected = code;
    draftOf(s, code);
    m.view = 'form';
    m.step = advance && narrow() ? 'details' : 'pick';
    if (m.duplicates[code]) {
      m.view = 'duplicate';
      m.result = { receipt: m.duplicates[code], extra: hasDetails(draftOf(s, code)) };
    }
    render();
    if (m.view === 'duplicate') focus('[data-report-command="other"]');
    else if (m.step === 'details') focus('[data-report-command="back"]');
    else focus('[data-report-category][value="' + CSS.escape(code) + '"]');
  }

  function onClick(event) {
    const target = event.target;
    const category = target?.closest?.('[data-report-category]');
    if (category) {
      if (!s || s.submitting) return;
      select(category.value, !arrowSelecting);
      arrowSelecting = false;
      return;
    }
    const commandEl = target?.closest?.('[data-report-command]');
    if (!commandEl || !s) return;
    const command = commandEl.dataset.reportCommand;
    const m = mode(s);
    if (command === 'close' || command === 'cancel') { requestClose(); return; }
    if (command === 'keep') { s.confirm = false; render(); focus('[data-report-command="close"]'); return; }
    if (command === 'discard' || command === 'done') { destroyView(); return; }
    if (command === 'login') { void login(); return; }
    if (s.submitting || s.confirm) return;
    if (command === 'back' || command === 'other') {
      m.view = 'form';
      m.step = 'pick';
      if (command === 'other') m.selected = null;
      render();
      focus(m.selected ? '[data-report-category]:checked' : '[data-report-category]');
    } else if (command === 'next') {
      if (m.selected) { m.step = 'details'; render(); focus('[data-report-command="back"]'); }
    } else if (command === 'switch') {
      select(commandEl.dataset.value, true);
    } else if (command === 'account') {
      if (s.target.kind === 'profile' || s.target.anonymous) return;
      s.account = !s.account;
      const next = mode(s);
      next.step = narrow() && next.selected ? 'details' : 'pick';
      render();
      focus(next.step === 'details' ? '[data-report-command="back"]' : '[data-report-category]');
    } else if (command === 'context') {
      viewContext();
    } else if (command === 'retry') {
      void send();
    }
  }

  function fieldError(code, field, key) {
    if (key === 'note.long') return r(key, { max: noteLimit(code) });
    return r(key);
  }

  function onInput(event) {
    if (!s || s.submitting) return;
    const el = event.target;
    const field = el?.dataset?.reportInput;
    if (field !== 'note' && field !== 'sourceUrl') return;
    const m = mode(s);
    const code = m.selected;
    if (!code) return;
    const draft = draftOf(s, code);
    draft[field] = el.value;
    const errors = validateReportInput(targetOf(s), code, draft);
    m.errors[code] ??= {};
    if (field === 'note' && ['note.error', 'note.long'].includes(errors.note)) m.errors[code].note = errors.note;
    else if (m.errors[code][field]) {
      if (errors[field]) m.errors[code][field] = errors[field];
      else delete m.errors[code][field];
    }
    updateField(code, field);
    if (field === 'note') {
      const counter = dialog.querySelector('[data-report-counter]');
      if (counter) counter.textContent = reportLength(draft.note.trim()) + '/' + noteLimit(code);
    }
  }

  function updateField(code, field) {
    const el = dialog.querySelector('[data-report-input="' + field + '"]');
    const error = dialog.querySelector('[data-report-error="' + field + '"]');
    const key = mode(s).errors[code]?.[field];
    if (error) error.textContent = key ? fieldError(code, field, key) : '';
    if (el) {
      if (key) el.setAttribute('aria-invalid', 'true');
      else el.removeAttribute('aria-invalid');
    }
  }

  function onChange(event) {
    if (!s || s.submitting) return;
    const el = event.target;
    const signal = el?.dataset?.reportSignal;
    if (!signal) return;
    const draft = draftOf(s);
    draft.signals = el.checked
      ? Array.from(new Set([...draft.signals, signal]))
      : draft.signals.filter((item) => item !== signal);
    const check = el.parentElement?.querySelector('.report-chip-check');
    if (check) check.textContent = el.checked ? '✓' : '';
    const m = mode(s);
    const errors = m.errors[m.selected];
    if (errors?.signals) {
      const next = validateReportInput(targetOf(s), m.selected, draft);
      if (next.signals) errors.signals = next.signals;
      else delete errors.signals;
      const error = dialog.querySelector('[data-report-error="signals"]');
      if (error) error.textContent = errors.signals ? fieldError(m.selected, 'signals', errors.signals) : '';
      const group = el.closest?.('.report-signals');
      if (group) {
        if (errors.signals) group.setAttribute('aria-invalid', 'true');
        else group.removeAttribute('aria-invalid');
      }
    }
  }

  function summary() {
    const target = s.target;
    const account = s.account || target.kind === 'profile';
    const code = mode(s).selected;
    const author = account || code === AUTOMATED;
    const name = target.name || t('common.anonymous');
    const avatar = target.anonymous ? '·' : (Array.from(name)[0] ?? '·');
    const type = target.kind === 'post' ? r('type.reply')
      : target.kind === 'profile' ? r('type.account') : targetKindLabel(target.kind);
    const from = target.kind === 'profile' ? '' :
      r(target.kind === 'post' ? 'ai.from.reply' : 'ai.from.post');
    const heading = author
      ? r('ai.target', { name })
      : name + ' · ' + type;
    return '<div class="report-summary">' +
      '<span class="report-summary-avatar" aria-hidden="true">' + e(avatar) + '</span>' +
      '<div><strong>' + e(heading) + '</strong>' +
      (author && from ? '<small>' + e(from) + '</small>' : '') +
      (target.preview && !account ? '<p>' + e(target.preview) + '</p>' :
        target.preview && target.kind === 'profile' ? '<p>' + e(target.preview) + '</p>' : '') +
      '</div></div>';
  }

  function contextAvailable() {
    return Boolean(s?.target.kind === 'thread' && s.target.context && !s.account &&
      mode(s).selected === MISINFO && root?.querySelector?.('details.community-notes'));
  }

  function contextButton() {
    return contextAvailable()
      ? '<div class="report-context">' + button('context', r('context.view') + ' ›') + '</div>'
      : '';
  }

  function viewContext() {
    if (!contextAvailable()) return;
    const notes = root.querySelector('details.community-notes');
    if (!notes) return;
    const state = s;
    hide();
    notes.open = true;
    notes.scrollIntoView?.({ block: 'start' });
    const summaryEl = notes.querySelector('summary');
    summaryEl?.focus?.({ preventScroll: true });
    returnBar = doc.createElement('div');
    returnBar.className = 'forum-shell report-return';
    applyTheme(returnBar);
    returnBar.innerHTML = button('return', r('context.return'), { primary: true });
    returnBar.querySelector('button').addEventListener('click', () => {
      if (s === state && currentAccount() === state.owner) show();
    });
    doc.body.append(returnBar);
  }

  function picker() {
    const m = mode(s);
    const target = targetOf(s);
    const disabled = s.submitting ? ' disabled' : '';
    let html = '';
    for (const [group, codes] of reportGroups(target)) {
      html += '<fieldset class="report-group"' + disabled + '><legend>' + e(r(group)) + '</legend><div class="report-options">';
      for (const code of codes) {
        const desc = code === MISINFO ? r('cat.misinfo.desc')
          : code === AUTOMATED && !s.account ? r('cat.ai.desc') : '';
        html += '<label class="report-option"><input type="radio" name="report-category" data-report-category value="' +
          e(code) + '" data-rfocus="category-' + e(code) + '"' + (m.selected === code ? ' checked' : '') + '>' +
          '<span class="report-option-copy"><span>' + e(reasonCodeLabel(code)) + '</span>' +
          (desc ? '<small>' + e(desc) + '</small>' : '') + '</span>' +
          (m.duplicates[code] ? '<small class="report-already">' + e(r('cat.reported')) + '</small>' : '') +
          '</label>';
      }
      html += '</div></fieldset>';
    }
    if (target.kind === 'profile') html += '<p class="report-hint">' + e(r('profile.misinfo.hint')) + '</p>';
    else if (!target.anonymous) {
      const current = s.account;
      const label = current
        ? r(target.kind === 'post' ? 'entry.reply' : 'entry.post')
        : r('entry.account');
      html += button('account', label, { cls: 'report-link', disabled: s.submitting });
    }
    return html;
  }

  function failureHtml(failure) {
    if (!failure) return '';
    let html = '';
    const messages = {
      unavailable: r('error.unavailable'),
      auth: r('error.auth'),
      gone: s.target.kind === 'profile' ? r('error.noaccount') : r('error.gone'),
      self: r('error.self'),
      origin: r('error.origin'),
      category: r('error.category'),
      invalid: r('error.field'),
      legacyTooLong: r('error.legacyTooLong'),
      unknown: r('error.unknown'),
      receipt: r('error.receipt'),
      duplicateOther: r('error.duplicateOther', { category: reasonCodeLabel(failure.category) }),
    };
    if (failure.kind === 'limit') {
      const active = limited();
      const minutes = Math.max(1, Math.ceil((limitUntil - Date.now()) / 60000));
      const text = failure.retryAfterMs
        ? (active ? r('limit.body', { minutes }) : r('limit.ready'))
        : r('limit.body.unknown');
      html = '<div class="report-error" role="alert" data-report-alert tabindex="-1"><strong>' + e(r('limit.title')) +
        '</strong><p data-report-limit>' + e(text) + '</p></div>';
    } else if (failure.kind === 'fields') {
      html = '<div class="report-error" role="alert" data-report-alert tabindex="-1">' + e(r('error.field')) + '</div>';
    } else {
      html = '<div class="report-error" role="alert" data-report-alert tabindex="-1"><p>' + e(messages[failure.kind] ?? messages.unknown) + '</p>' +
        (failure.kind === 'auth' ? button('login', r('login.action')) : '') + '</div>';
    }
    return html;
  }

  function details() {
    const m = mode(s);
    const code = m.selected;
    if (!code) return '<p class="report-prompt">' + e(r('picker.prompt')) + '</p>';
    const draft = draftOf(s, code);
    const errors = m.errors[code] ?? {};
    const disabled = s.submitting ? ' disabled' : '';
    const error = (field) => '<span class="report-field-error" id="report-error-' + field +
      '" data-report-error="' + field + '" role="alert">' + e(errors[field] ? fieldError(code, field, errors[field]) : '') + '</span>';
    const aria = (field, extra = '') => ' aria-describedby="report-error-' + field + extra + '"' +
      (errors[field] ? ' aria-invalid="true"' : '');
    let html = '<h3 tabindex="-1" data-report-detail-title>' + e(reasonCodeLabel(code)) + '</h3>';
    html += failureHtml(m.failures[code]);
    html += '<fieldset class="report-detail-fields"' + disabled + '>';
    if (REPORT_SIGNALS[code]) {
      const question = code === MISINFO ? 'misinfo.question' : 'ai.question';
      html += '<fieldset class="report-signals" aria-describedby="report-error-signals' +
        (code === MISINFO ? ' report-opinion' : '') + '"' + (errors.signals ? ' aria-invalid="true"' : '') + '"><legend>' + e(r(question)) + '</legend>';
      if (code === MISINFO) html += '<p class="report-hint" id="report-opinion">' + e(r('misinfo.opinion')) + '</p>';
      html += '<div class="report-chips">';
      for (const signal of REPORT_SIGNALS[code]) {
        const checked = draft.signals.includes(signal);
        html += '<label class="report-chip"><input type="checkbox" data-report-signal="' + e(signal) +
          '" data-rfocus="signal-' + e(signal) + '"' + (checked ? ' checked' : '') + '>' +
          '<span class="report-chip-check" aria-hidden="true">' + (checked ? '✓' : '') + '</span>' +
          '<span>' + e(reportSignalLabel(code, signal)) + '</span></label>';
      }
      html += '</div>' + error('signals') + '</fieldset>';
    }
    if (code === AUTOMATED) {
      html += '<p class="report-hint">' + e(r('ai.hint')) + '</p>' +
        button('switch', r('ai.switch'), { cls: 'report-link', value: 'impersonation' });
    }
    if (code === MISINFO) {
      html += '<div class="report-input"><label for="report-source-url">' + e(r('misinfo.url')) + '</label>' +
        '<input id="report-source-url" type="url" inputmode="url" autocomplete="off" data-report-input="sourceUrl" data-rfocus="sourceUrl" placeholder="https://" value="' +
        e(draft.sourceUrl) + '"' + aria('sourceUrl', ' report-privacy') + '>' + error('sourceUrl') + '</div>';
    }
    html += '<div class="report-input"><label for="report-note">' + e(r(code === 'other' ? 'other.note' : 'note')) + '</label>' +
      '<textarea id="report-note" rows="3" data-report-input="note" data-rfocus="note"' +
      (code === 'other' ? ' required' : '') +
      (code === MISINFO ? ' placeholder="' + e(r('misinfo.note.placeholder')) + '"' : '') +
      aria('note', ' report-counter report-privacy') + '>' + e(draft.note) + '</textarea>' +
      '<span class="report-counter" id="report-counter" data-report-counter>' + reportLength(draft.note.trim()) + '/' + noteLimit(code) + '</span>' +
      error('note') + '</div>';
    html += '<p class="report-hint" id="report-privacy">' + e(r('privacy.input')) + '</p></fieldset>';
    html += contextButton();

    return html;
  }

  function assurances() {
    if (!mode(s).selected) return '';
    const html = '<ul class="report-assurances">' +
      '<li><span aria-hidden="true">🔒</span> ' + e(r('before.private')) + '</li>' +
      '<li><span aria-hidden="true">👤</span> ' + e(r('before.manual', { reviewer: r('reviewer.' + expectedReportReviewer(buildReportRequest(targetOf(s), mode(s).selected, draftOf(s)))) })) + '</li>' +
      '<li><span aria-hidden="true">✓</span> ' + e(r('before.noaction')) + '</li></ul>';
    return html;
  }

  function resultHtml() {
    const m = mode(s);
    const code = m.selected;
    const receipt = m.result?.receipt;
    const reviewer = reviewerOf(receipt);
    if (m.view === 'success') {
      return '<div class="report-result"><p><strong>' + e(reasonCodeLabel(code)) + ' · ' + e(s.target.name || t('common.anonymous')) + '</strong></p>' +
        '<p>' + e(completionCopy(reviewer)) + '</p>' +
        '<p>' + e(r('success.anonymous')) + '</p><p>' + e(r('success.recorded')) + '</p>' +
        '<p>' + e(r('success.public')) + '</p>' +
        completionFeedback(reviewer).map((copy) => '<p>' + e(copy) + '</p>').join('') +
        '<p>' + e(r('success.id', { id: receipt.id })) + '</p>' + contextButton() + '</div>';
    }
    if (m.view === 'duplicate') {
      const d = draftOf(s, code);
      let html = '<div class="report-result"><p>' + e(r('duplicate.' + reviewer, { category: reasonCodeLabel(code) })) + '</p>' +
        completionFeedback(reviewer, true).map((copy) => '<p>' + e(copy) + '</p>').join('');
      if (m.result?.extra) {
        html += '<p><strong>' + e(r('duplicate.extra')) + '</strong></p>';
        const saved = [
          ...d.signals.map((signal) => reportSignalLabel(code, signal)),
          d.sourceUrl.trim(), d.note,
        ].filter(Boolean).join('\n');
        html += '<textarea class="report-copy" readonly rows="4" aria-label="' + e(r('note')) + '" data-rfocus="copy">' + e(saved) + '</textarea>';
      }
      return html + '</div>';
    }
    if (m.view === 'gone') {
      return '<div class="report-result"><div class="report-error" role="alert">' +
        e(r(s.target.kind === 'profile' ? 'error.noaccount' : 'error.gone')) + '</div>' +
        preservedText() + '</div>';
    }
    return '';
  }

  function preservedText() {
    const d = draftOf(s);
    const code = mode(s).selected;
    const saved = [...d.signals.map((signal) => reportSignalLabel(code, signal)), d.sourceUrl.trim(), d.note]
      .filter(Boolean).join('\n');
    return saved ? '<textarea class="report-copy" readonly rows="4" aria-label="' + e(r('note')) + '">' + e(saved) + '</textarea>' : '';
  }

  function renderExpired() {
    if (!s || !dialog) return;
    content.innerHTML =
      '<header class="report-dialog-header"><h2 id="report-dialog-title">' + e(t('report.action')) + '</h2>' +
      button('discard', r('close')) + '</header>' +
      '<div class="report-dialog-body"><p role="alert">' + e(r('error.auth')) + '</p></div>' +
      '<footer class="report-dialog-footer">' + button('login', r('login.action'), { primary: true }) + '</footer>';
    if (live) live.textContent = '';
  }

  function render() {
    if (!s || !dialog) return;
    if (s.authRequired && currentAccount() === null) { renderExpired(); return; }
    const active = doc.activeElement;
    const focusKey = active && dialog.contains(active) ? active.dataset?.rfocus : null;
    const selection = active && ['TEXTAREA'].includes(active.tagName)
      ? [active.selectionStart, active.selectionEnd] : null;
    const previousBody = content.querySelector('.report-dialog-body');
    const scroll = previousBody?.scrollTop ?? 0;
    const m = mode(s);
    const target = s.target;
    const entryKey = s.account || target.kind === 'profile' ? 'account' : target.kind === 'post' ? 'reply' : 'post';
    let title = r('picker.title.' + entryKey);
    if (m.view === 'success') title = completionCopy('title');
    if (m.view === 'duplicate') title = r('duplicate.title');
    if (s.confirm) title = r('discard.title');

    let html = '<header class="report-dialog-header"><h2 id="report-dialog-title">' + e(title) + '</h2>' +
      button('close', r('close')) + '</header>';

    if (s.confirm) {
      html += '<div class="report-dialog-body report-confirm"><p>' + e(r('discard.title')) + '</p></div>' +
        '<footer class="report-dialog-footer">' + button('keep', r('discard.keep')) +
        button('discard', r('discard.confirm'), { primary: true }) + '</footer>';
    } else if (s.owner === null) {
      html += '<div class="report-dialog-body">' + summary() + '<p>' + e(r('login')) + '</p></div>' +
        '<footer class="report-dialog-footer">' + button('cancel', r('cancel')) +
        button('login', r('login.action'), { primary: true }) + '</footer>';
    } else if (m.view !== 'form') {
      html += '<div class="report-dialog-body">' + resultHtml() + '</div><footer class="report-dialog-footer">' +
        (m.view === 'duplicate' ? button('other', r('duplicate.other')) : '') +
        button('done', r('done'), { primary: true }) + '</footer>';
    } else {
      const mobile = narrow();
      const picking = mobile && m.step === 'pick';
      const code = m.selected;
      const failure = code ? m.failures[code] : null;
      html += '<form class="report-dialog-form" data-report-dialog-form novalidate aria-busy="' + String(s.submitting) + '">' +
        '<div class="report-dialog-body">' + summary() +
        '<div class="report-dialog-grid' + (mobile ? ' is-mobile' : '') + '">';
      if (!mobile || picking) html += '<section class="report-picker" aria-label="' + e(r('picker.prompt')) + '">' +
        (mobile ? '<button type="button" class="report-mobile-back" hidden></button>' : '') + picker() + '</section>';
      if (!mobile || !picking) html += '<section class="report-details">' +
        (mobile ? button('back', r('back'), { cls: 'report-link' }) : '') + details() + '</section>';
      html += '</div></div>' + (picking ? '' : assurances()) + '<footer class="report-dialog-footer">' + button('cancel', r('cancel'));
      if (picking) {
        if (code) html += button('next', r('picker.prompt'), { disabled: true, cls: 'visually-hidden' });
      } else {
        const retry = failure && ['unknown', 'receipt', 'unavailable', 'limit'].includes(failure.kind);
        const blocked = s.submitting || !code || limited() || inFlight.has(lockKey(s, code)) ||
          ['category', 'auth', 'self', 'gone', 'origin'].includes(failure?.kind);
        html += button('submit', r(s.submitting ? 'sending' : retry ? 'retry' : 'submit'), {
          primary: true, disabled: Boolean(blocked), type: 'submit',
        });
      }
      html += '</footer></form>';
    }
    content.innerHTML = html;
    if (!s.confirm && s.owner !== null && m.view === 'form' && m.selected) {
      const note = content.querySelector('[data-report-input="note"]');
      if (note) note.value = draftOf(s).note;
    }
    const body = content.querySelector('.report-dialog-body');
    if (body) body.scrollTop = scroll;
    if (focusKey) {
      const restore = Array.from(dialog.querySelectorAll('[data-rfocus]')).find((el) => el.dataset.rfocus === focusKey);
      if (restore && !restore.disabled) {
        restore.focus({ preventScroll: true });
        if (selection && restore.setSelectionRange) restore.setSelectionRange(selection[0], selection[1]);
      } else dialog.focus({ preventScroll: true });
    }
  }

  function startCountdown() {
    if (countdown !== null || !limited()) return;
    const tick = () => {
      countdown = null;
      if (!s) return;
      const label = dialog?.querySelector('[data-report-limit]');
      if (limited()) {
        if (label) label.textContent = r('limit.body', { minutes: Math.max(1, Math.ceil((limitUntil - Date.now()) / 60000)) });
        countdown = schedule(tick);
      } else {
        limitUntil = 0;
        if (s.owner !== null) {
          for (const m of s.modes) {
            for (const [code, failure] of Object.entries(m.failures)) {
              if (failure.kind === 'limit' && failure.retryAfterMs) delete m.failures[code];
            }
          }
          render();
          if (live) live.textContent = r('limit.ready');
        }
      }
    };
    countdown = schedule(tick);
  }

  function schedule(fn) {
    return windowLike?.setTimeout ? windowLike.setTimeout(fn, 1000) : setTimeout(fn, 1000);
  }

  async function send() {
    if (!s || s.submitting || s.confirm || s.owner === null) return;
    const state = s;
    const m = mode(state);
    const code = m.selected;
    if (!code || m.view !== 'form') return;
    if (currentAccount() !== state.owner) {
      sync();
      return;
    }
    const failure = m.failures[code];
    if (limited() || ['category', 'auth', 'self', 'gone', 'origin'].includes(failure?.kind)) return;
    const key = lockKey(state, code);
    if (inFlight.has(key)) return;
    const target = targetOf(state);
    const draft = draftOf(state, code);
    const errors = validateReportInput(target, code, draft);
    m.errors[code] = errors;
    if (Object.keys(errors).length) {
      render();
      const first = Object.keys(errors)[0];
      focus(first === 'signals' ? '[data-report-signal]' : '[data-report-input="' + first + '"]');
      return;
    }
    const request = buildReportRequest(target, code, draft);
    const fingerprint = JSON.stringify(request);
    if (!m.attempts[code] || m.attempts[code].fingerprint !== fingerprint) {
      m.attempts[code] = { fingerprint, id: submissionId() };
    }
    request.submissionId = m.attempts[code].id;
    setReportSubmitGuard(request, () => {
      if (startedEpoch !== epoch || currentAccount() !== state.owner) {
        throw { code: 'account_changed', status: 401 };
      }
    });
    const retrying = Boolean(m.attempts[code].sent);
    m.attempts[code].sent = true;

    // Synchronous lock: set before rendering or calling the client.
    state.submitting = true;
    inFlight.add(key);
    delete m.failures[code];
    const startedEpoch = epoch;
    render();
    if (live) live.textContent = r('sending');

    let receipt = null;
    let outcome = null;
    let timeout = null;
    try {
      const pending = Promise.resolve().then(() => {
        if (startedEpoch !== epoch || currentAccount() !== state.owner) throw { code: 'account_changed', status: 401 };
        return submit(request, getSession());
      });
      const expired = new Promise((_, reject) => {
        timeout = setTimeout(() => reject(new Error('report_timeout')), timeoutMs);
      });
      receipt = await Promise.race([pending, expired]);
      const validId = receipt && (
        (typeof receipt.id === 'number' && Number.isFinite(receipt.id)) ||
        (typeof receipt.id === 'string' && receipt.id.trim() !== '')
      );
      const matchesTarget = validId && receipt.targetKind === request.targetKind &&
        String(receipt.targetRef) === request.targetRef;
      if (!matchesTarget) outcome = { kind: 'receipt' };
      else if (receipt.reasonCode !== code) {
        if (receipt.duplicate) {
          outcome = { kind: 'duplicateOther', category: receipt.reasonCode };
          if (reportGroups(target).some(([, codes]) => codes.includes(receipt.reasonCode))) {
            m.duplicates[receipt.reasonCode] = receipt;
          }
        } else outcome = { kind: 'receipt' };
      }
    } catch (error) {
      outcome = classify(error);
    } finally {
      if (timeout !== null) clearTimeout(timeout);
      if (startedEpoch === epoch) inFlight.delete(key);
      state.submitting = false;
    }

    if (startedEpoch !== epoch || currentAccount() !== state.owner) {
      if (startedEpoch === epoch) {
        if (currentAccount() === null && outcome?.kind === 'auth') {
          state.authRequired = true;
          m.failures[code] = outcome;
        }
        sync();
      }
      return;
    }

    if (outcome) {
      m.failures[code] = outcome;
      if (outcome.kind === 'limit') {
        limitOwner = state.owner;
        limitUntil = outcome.retryAfterMs ? Date.now() + outcome.retryAfterMs : 0;
      }
      if (outcome.kind === 'fields') {
        m.errors[code] = {};
        if (outcome.fields.signals && !REPORT_SIGNALS[code]) {
          // No signals control exists for this category; still show a clear message.
          outcome.kind = 'invalid';
        }
        if (narrow()) m.step = 'details';
        for (const field of Object.keys(outcome.fields)) {
          m.errors[code][field] = outcome.messages?.[field] ??
            (field === 'sourceUrl' ? 'misinfo.url.error' : field === 'signals' ? 'error.signals' : 'error.field');
        }
      }
      if (outcome.kind === 'gone') m.view = 'gone';
      if (outcome.kind === 'auth') {
        // Keep the draft only for the original account until it signs in again.
        state.authRequired = true;
      }
    } else if (receipt.duplicate && !(retrying && receipt.replayed === true)) {
      m.duplicates[code] = receipt;
      m.result = { receipt, extra: hasDetails(draft) };
      m.view = 'duplicate';
    } else {
      m.result = { receipt };
      m.view = 'success';
      m.drafts[code] = { note: '', sourceUrl: '', signals: [] };
      delete m.attempts[code];
    }

    if (s === state) {
      if (dialog?.open || returnBar) {
        state.confirm = false;
        render();
        if (live) live.textContent = outcome ? '' : [r(m.view === 'success' ? 'success.title' : 'duplicate.title'),
          ...completionFeedback(reviewerOf(receipt), m.view !== 'success')].join(' ');
        if (dialog?.open) {
          if (m.view === 'success' || m.view === 'gone') focus('[data-report-command="done"]');
          else if (m.view === 'duplicate') focus('[data-report-command="other"]');
          else focus('[data-report-alert]');
        }
        startCountdown();
      } else {
        retained = outcome ? state : retained;
      }
    } else {
      if (outcome) retained = state;
      const message = outcome
        ? (outcome.kind === 'unavailable' ? r('error.unavailable') : r('closed.failed'))
        : [r(m.view === 'success' ? 'success.title' : 'duplicate.title'),
          ...completionFeedback(reviewerOf(receipt), m.view !== 'success')].join(' ');
      showToast(message);
      notify(message, Boolean(outcome));
    }
  }

  function showToast(message) {
    if (!doc?.body) return;
    toast?.remove();
    toast = doc.createElement('div');
    toast.className = 'forum-shell report-toast';
    toast.setAttribute('role', 'status');
    toast.setAttribute('aria-live', 'polite');
    applyTheme(toast);
    toast.textContent = message;
    const close = doc.createElement('button');
    close.type = 'button';
    close.className = 'secondary-action';
    close.textContent = r('close');
    close.addEventListener('click', () => { toast?.remove(); toast = null; });
    toast.append(close);
    doc.body.append(toast);
  }

  async function login() {
    if (!s) return;
    const state = s;
    pendingLogin = { state };
    hide();
    s = null;
    if (content) content.innerHTML = '';
    try {
      await requestLogin(state.origin);
    } catch {
      if (pendingLogin?.state === state) {
        pendingLogin = null;
        s = state;
        show();
      }
    }
  }

  function sync() {
    const account = currentAccount();
    if (dialog) applyTheme(dialog);
    if (returnBar) applyTheme(returnBar);

    if (pendingLogin) {
      const state = pendingLogin.state;
      const current = route();
      if (account !== null && state.owner !== null && account !== state.owner) {
        resetAll();
        return;
      }
      if (account !== null && current === state.origin) {
        const trigger = findTrigger(state);
        // Wait until the original page has rendered.
        if (!trigger) {
          if (state.owner === null) {
            // The original content may belong to the newly signed-in user.
            // Discard only after the route finished loading (finishLogin handles it).
          } else {
            return;
          }
          return;
        }
        pendingLogin = null;
        state.owner = account;
        state.authRequired = false;
        for (const m of state.modes) {
          for (const [code, failure] of Object.entries(m.failures)) {
            if (failure.kind === 'auth') delete m.failures[code];
          }
        }
        const d = trigger.dataset;
        state.target.name = String(d.reportName ?? '');
        state.target.preview = String(d.reportPreview ?? '');
        state.target.anonymous = d.reportAnonymous === 'true';
        state.target.context = d.reportContext === 'true';
        state.target.authorDid = d.reportAnonymous === 'true' ? '' : String(d.reportAuthor ?? '');
        s = state;
        show();
        return;
      }
      if (!current.startsWith('#/login') && current !== state.origin) {
        resetAll();
      }
      return;
    }

    if (s && s.owner !== account) {

      if (account === null && s.authRequired) {
        // Keep the private draft in memory for the same account, but hide it
        // behind a minimal sign-in prompt while the session is expired.
        returnBar?.remove();
        returnBar = null;
        renderExpired();
        return;
      }
      resetAll();
      return;
    }
    if (s && s.owner !== null && s.owner === account && s.authRequired && content &&
        !content.querySelector('[data-report-dialog-form]')) {
      s.authRequired = false;
      for (const m of s.modes) {
        for (const [code, failure] of Object.entries(m.failures)) {
          if (failure.kind === 'auth') delete m.failures[code];
        }
      }
      render();
    }
    if (retained && retained.owner !== account) retained = null;
    if (limitOwner !== null && limitOwner !== account) {
      limitOwner = null;
      limitUntil = 0;
    }
    if (s?.target && dialog) {
      // Keep the dialog mounted outside the app root so page rerenders
      // preserve fields, focus and submission state.
    }
  }

  function finishLoginRoute() {
    if (!pendingLogin) return;
    const state = pendingLogin.state;
    const account = currentAccount();
    if (account !== null && route() === state.origin && !findTrigger(state)) {
      if (state.owner !== null && state.owner === account) {
        // Same account, but the original entry is no longer available.
        state.authRequired = false;
        pendingLogin = null;
        s = state;
        for (const m of state.modes) {
          for (const [code, failure] of Object.entries(m.failures)) {
            if (failure.kind === 'auth') delete m.failures[code];
          }
        }
        const m = mode(state);
        m.view = 'gone';
        show();
      } else {
        pendingLogin = null;
      }
    }
  }

  function beforeUnload(event) {
    if (dirty() || dirty(pendingLogin?.state)) {
      event.preventDefault();
      event.returnValue = '';
    }
  }
  windowLike?.addEventListener?.('beforeunload', beforeUnload);

  return {
    open,
    openFrom,
    sync,
    finishLoginRoute,
    reset() { resetAll(); },
    destroy() {
      resetAll();
      media?.removeEventListener?.('change', onMedia);
      windowLike?.removeEventListener?.('beforeunload', beforeUnload);
      dialog?.remove();
      dialog = null;
      content = null;
      live = null;
    },
    isPendingLogin() { return Boolean(pendingLogin); },
  };
}
