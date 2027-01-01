import { escapeHtml } from './forum_shell_renderer.mjs';
import { t } from './web_i18n.mjs';

// Per-item signature information, shown only inside that item's "⋯ › 內容資訊".
// U1 2.2 (Q11 closed): public content has exactly two signature states,
// S (Elix content, server reports sig_verified === true) and
// SE (explicitly external or federated content). There is no failure state.
// If the data is missing or not loaded, no signature text is shown and neither
// state is inferred; the "⋯" entry itself stays available.

export function contentInfoState({ sigVerified = null, isExternal = false } = {}) {
  if (isExternal === true) return 'external';
  if (sigVerified === true) return 'verified';
  return null;
}

export function renderContentInfo({ contentId = '', sigVerified = null, isExternal = false } = {}) {
  const state = contentInfoState({ sigVerified, isExternal });
  const key = state === 'verified' ? 'content.signature.verified' : 'content.signature.external';
  const result = state === null ? '' : '<p class="content-info-result">' + escapeHtml(t(key)) + '</p><p>' + escapeHtml(t(key + '.summary')) + '</p><p>' + escapeHtml(t(key + '.explain')) + '</p>';
  return '<details class="content-info" data-content-info="' + escapeHtml(contentId) + '"' + (state ? ' data-signature-state="' + state + '"' : '') + '><summary class="content-info-trigger" aria-label="' + escapeHtml(t('common.moreOptions')) + '" title="' + escapeHtml(t('content.info.title')) + '"><span aria-hidden="true">⋯</span></summary><div class="content-info-panel"><p class="content-info-title">' + escapeHtml(t('content.info.title')) + '</p>' + result + '</div></details>';
}
