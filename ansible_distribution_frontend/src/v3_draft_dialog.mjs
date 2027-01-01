import { draftText } from './v3_draft_copy.mjs';

let sequence = 0;

// Returns the selected action. Escape and dismissal always return cancelValue.
export function showDraftDialog({
  document: doc = globalThis.document,
  title,
  body,
  actions,
  cancelValue = 'cancel',
  kind = '',
}) {
  if (!doc?.createElement || !doc.body) return Promise.resolve(cancelValue);
  return new Promise((resolve) => {
    const previous = doc.activeElement;
    const dialog = doc.createElement('dialog');
    const uid = 'draft-modal-' + (++sequence);
    dialog.className = 'draft-confirm-dialog';
    dialog.setAttribute('data-draft-dialog', kind);
    dialog.setAttribute('aria-labelledby', uid + '-title');
    dialog.setAttribute('aria-describedby', uid + '-body');
    dialog.setAttribute('role', 'alertdialog');

    const heading = doc.createElement('h2');
    heading.id = uid + '-title';
    heading.textContent = title;
    const text = doc.createElement('p');
    text.id = uid + '-body';
    text.textContent = body;
    const error = doc.createElement('p');
    error.className = 'draft-confirm-error';
    error.setAttribute('role', 'alert');
    const footer = doc.createElement('div');
    footer.className = 'draft-modal-actions';
    let busy = false;
    let finished = false;
    const buttons = [];

    function finish(value) {
      if (finished) return;
      finished = true;
      try { if (dialog.open) dialog.close?.(); } catch {}
      dialog.remove();
      try { previous?.focus?.(); } catch {}
      resolve(value);
    }

    for (const action of actions) {
      const button = doc.createElement('button');
      button.type = 'button';
      button.className = action.style ?? 'secondary-action';
      button.textContent = action.label;
      button.setAttribute('data-draft-dialog-action', action.value);
      button.onclick = async () => {
        if (busy || finished) return;
        if (!action.run) { finish(action.value); return; }
        busy = true;
        error.textContent = '';
        for (const b of buttons) b.disabled = true;
        let failure = null;
        try { failure = await action.run(); }
        catch { failure = action.error ?? ''; }
        busy = false;
        if (!failure) { finish(action.value); return; }
        error.textContent = failure;
        for (const b of buttons) b.disabled = false;
      };
      buttons.push(button);
      footer.append(button);
    }
    dialog.addEventListener('cancel', (event) => {
      event.preventDefault();
      if (!busy) finish(cancelValue);
    });
    dialog.addEventListener('close', () => {
      if (!finished) finish(cancelValue);
    });
    dialog.append(heading, text, error, footer);
    doc.body.append(dialog);
    try {
      if (typeof dialog.showModal === 'function') dialog.showModal();
      else dialog.setAttribute('open', '');
    } catch {
      finish(cancelValue);
      return;
    }
    const safe = actions.findIndex((a) => a.value === cancelValue);
    buttons[safe >= 0 ? safe : 0]?.focus?.();
  });
}

export function showLeaveDraftDialog({ document, locale, save, discard }) {
  const t = (key) => draftText(locale, key);
  const actions = [
    { value: 'continue', label: t('drafts.close.keepWriting') },
  ];
  if (save) {
    actions.push({ value: 'keep', label: t('drafts.close.keepAndClose'), style: 'primary-action',
      run: save, error: t('drafts.status.saveFailedLocal') });
  } else {
    // Still offer keeping the draft. Without an account it cannot be stored,
    // so choosing it must leave the editor open and explain why.
    actions.push({ value: 'keep', label: t('drafts.close.keepAndClose'), style: 'primary-action',
      run: async () => t('drafts.close.guest'), error: t('drafts.close.guest') });
  }
  actions.push({ value: 'discard', label: t('drafts.close.discard'), style: 'danger-action',
    run: discard, error: t('drafts.close.removeFailed') });
  return showDraftDialog({
    document,
    kind: 'leave',
    title: t('drafts.close.title'),
    body: save ? t('drafts.close.keepBody') : t('drafts.close.guest'),
    actions,
    cancelValue: 'continue',
  });
}

export function leaveEditorDraft({ document, locale, draft, cache, isCurrent = () => true }) {
  const t = (key) => draftText(locale, key);
  const slot = draft.slot;
  return showLeaveDraftDialog({
    document,
    locale,
    save: slot ? async () => {
      if (!isCurrent() || draft.submitting) return t('drafts.status.saveFailedLocal');
      if (!slot.save) return t('drafts.status.saveFailedLocal');
      slot.save(draft);
      await cache.flush();
      return slot.status === 'saved' ? null : t('drafts.status.saveFailedLocal');
    } : null,
    discard: async () => {
      if (!isCurrent() || draft.submitting) return t('drafts.close.removeFailed');
      if (slot && !(await slot.remove())) return t('drafts.close.removeFailed');
      return null;
    },
  });
}
