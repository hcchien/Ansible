// Apple-style minimal UI renderers for V3 Drafts status, conflict compare,
// logout protection, and drafts list (client-side only, never SSR).

import { DRAFT_STATES } from './v3_drafts_client.mjs';

function escapeHtml(value) {
  return String(value ?? '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
}

export function draftStatusCopy(snapshot, locale = 'zh-TW') {
  const zh = String(locale).startsWith('zh');
  if (!snapshot?.state) return null;
  switch (snapshot.state) {
    case DRAFT_STATES.saved:
      return zh ? '已儲存' : 'Saved';
    case DRAFT_STATES.saving:
      return zh ? '儲存中…' : 'Saving…';
    case DRAFT_STATES.editing:
      return zh ? '編輯中（尚未同步）' : 'Editing (unsynced)';
    case DRAFT_STATES.offline:
      return zh ? '僅儲存在本機（離線）' : 'Saved locally (offline)';
    case DRAFT_STATES.saveFailed:
      return zh ? '儲存失敗' : 'Save failed';
    case DRAFT_STATES.authRequired:
      return zh ? '登入已失效，已保留本機加密草稿' : 'Sign in required — encrypted local copy kept';
    case DRAFT_STATES.locked:
      return zh ? '草稿已鎖定（僅存本機）' : 'Drafts locked (local only)';
    case DRAFT_STATES.undecryptable:
      return zh ? '無法解密這份草稿' : 'Unable to decrypt this draft';
    case DRAFT_STATES.conflict:
      return zh ? '偵測到版本衝突' : 'Version conflict detected';
    case DRAFT_STATES.publishing:
      return zh ? '發布中…' : 'Publishing…';
    case DRAFT_STATES.publishUnknown:
      return zh ? '無法確認是否已發布' : 'Publish status uncertain';
    case DRAFT_STATES.publishFailed:
      return zh ? '發布失敗，草稿已保留' : 'Publish failed — draft kept';
    case DRAFT_STATES.published:
      return zh ? '已發布' : 'Published';
    case DRAFT_STATES.discarding:
      return zh ? '捨棄中…' : 'Discarding…';
    case DRAFT_STATES.discarded:
      return zh ? '已捨棄' : 'Discarded';
    default:
      return null;
  }
}

export function renderDraftStatusBar(snapshot, locale = 'zh-TW') {
  const zh = String(locale).startsWith('zh');
  const label = draftStatusCopy(snapshot, locale);
  if (!label) return '';
  const badges = [];
  badges.push(`<span class="draft-status-pill" data-draft-state="${escapeHtml(snapshot.state)}">${escapeHtml(label)}</span>`);

  if (snapshot.localPersisted === false) {
    badges.push(`<span class="draft-status-warn">${escapeHtml(zh ? '本機寫入失敗，請勿關閉分頁' : 'Local save failed — keep this tab open')}</span>`);
  }
  if (snapshot.readOnlyLock) {
    badges.push(`<span class="draft-status-warn">${escapeHtml(zh ? '另一個分頁正在編輯此草稿（唯讀）' : 'Editing in another tab (read-only)')}</span>` +
      `<button type="button" class="draft-link-btn" data-draft-action="save-as-copy">${escapeHtml(zh ? '另存副本' : 'Save a copy')}</button>` +
      `<button type="button" class="draft-link-btn" data-draft-action="take-over">${escapeHtml(zh ? '接手編輯' : 'Take over')}</button>`);
  }
  if (snapshot.size?.warnAt90) {
    const pct = Math.min(999, Math.round(snapshot.size.ratio * 100));
    badges.push(`<span class="draft-status-warn">${escapeHtml(zh ? `草稿大小已達上限 ${pct}%` : `Draft size at ${pct}% of limit`)}</span>`);
  }
  if (snapshot.expiringSoon) {
    badges.push(`<span class="draft-status-warn">${escapeHtml(zh ? '此草稿即將到期（30 天保留）' : 'Draft expiring soon (30-day retention)')}</span>`);
  }
  if (snapshot.errorUi?.retryable) {
    badges.push(`<button type="button" class="draft-link-btn" data-draft-action="retry-sync">${escapeHtml(zh ? '重試' : 'Retry')}</button>`);
  }
  return `<div class="draft-status-bar" role="status" aria-live="polite">${badges.join('')}</div>`;
}

export function renderDraftConflictDialog(conflict, locale = 'zh-TW') {
  if (!conflict) return '';
  const zh = String(locale).startsWith('zh');
  const local = conflict.localDraft ?? {};
  const server = conflict.serverDraft ?? {};
  return `<section class="draft-dialog" role="dialog" aria-modal="true" aria-label="${escapeHtml(zh ? '草稿版本衝突' : 'Draft version conflict')}">
    <h3>${escapeHtml(zh ? '草稿在其他裝置已有更新' : 'This draft was updated elsewhere')}</h3>
    <div class="draft-conflict-grid">
      <div class="draft-conflict-col">
        <strong>${escapeHtml(zh ? '這台裝置的版本' : 'This device')}</strong>
        <h4>${escapeHtml(local.title || (zh ? '（無標題）' : '(Untitled)'))}</h4>
        <pre class="draft-conflict-body">${escapeHtml(local.body || '')}</pre>
      </div>
      <div class="draft-conflict-col">
        <strong>${escapeHtml(zh ? `伺服器版本（v${server.revision ?? '?'}）` : `Server version (v${server.revision ?? '?'})`)}</strong>
        <h4>${escapeHtml(server.title || (zh ? '（無標題）' : '(Untitled)'))}</h4>
        <pre class="draft-conflict-body">${escapeHtml(server.body || '')}</pre>
      </div>
    </div>
    <div class="draft-modal-actions">
      <button type="button" class="btn-primary" data-draft-conflict-action="keep_both">${escapeHtml(zh ? '兩份都保留（預設）' : 'Keep both (default)')}</button>
      <button type="button" data-draft-conflict-action="use_server">${escapeHtml(zh ? '使用伺服器版本' : 'Use server version')}</button>
      <button type="button" data-draft-conflict-action="keep_mine">${escapeHtml(zh ? '保留這台裝置的版本' : 'Keep this device version')}</button>
    </div>
  </section>`;
}

export function renderLogoutDraftDialog(prompt, locale = 'zh-TW') {
  if (!prompt?.needsChoice) return '';
  const zh = String(locale).startsWith('zh');
  const summary = prompt.hasPublishUnknown
    ? (zh ? '仍有未同步的草稿或發布結果尚未確認。登出前要如何處理？' : 'You have unsynced drafts or an unconfirmed publish. What would you like to do before signing out?')
    : (zh ? `尚有 ${prompt.unsyncedCount} 份草稿未同步到伺服器。登出前要如何處理？` : `${prompt.unsyncedCount} draft(s) have not synced yet. What would you like to do before signing out?`);
  return `<section class="draft-dialog" role="dialog" aria-modal="true" aria-label="${escapeHtml(zh ? '登出前確認草稿' : 'Confirm drafts before sign out')}">
    <h3>${escapeHtml(zh ? '尚有未同步的草稿' : 'Unsynced drafts remain')}</h3>
    <p>${escapeHtml(summary)}</p>
    <div class="draft-modal-actions">
      <button type="button" class="btn-primary" data-logout-draft-choice="keep_encrypted">${escapeHtml(zh ? '保留加密副本並登出' : 'Keep encrypted copy & sign out')}</button>
      <button type="button" data-logout-draft-choice="cancel">${escapeHtml(zh ? '取消' : 'Cancel')}</button>
      <button type="button" class="btn-danger" data-logout-draft-choice="discard">${escapeHtml(zh ? '捨棄並登出' : 'Discard & sign out')}</button>
    </div>
  </section>`;
}

export function renderDraftsListDrawer(drafts = [], locale = 'zh-TW') {
  const zh = String(locale).startsWith('zh');
  if (!drafts.length) {
    return `<section class="drafts-drawer"><p class="draft-empty">${escapeHtml(zh ? '目前沒有草稿' : 'No drafts yet')}</p></section>`;
  }
  const items = drafts.map((d) => `<article class="draft-list-item" data-draft-id="${escapeHtml(d.id)}">
    <div class="draft-list-meta">
      <strong>${escapeHtml(d.title || (zh ? '（無標題）' : '(Untitled)'))}</strong>
      <span>${escapeHtml(d.kind === 'reply' ? (zh ? '回覆' : 'Reply') : (d.post_type || 'thread'))}</span>
    </div>
    <p class="draft-list-excerpt">${escapeHtml(d.decryptError ? (zh ? '（已鎖定或無法解密）' : '(Locked or undecryptable)') : (d.body_excerpt || ''))}</p>
    <div class="draft-list-actions">
      <button type="button" data-draft-open="${escapeHtml(d.id)}">${escapeHtml(zh ? '繼續編輯' : 'Resume')}</button>
      <button type="button" data-draft-delete="${escapeHtml(d.id)}">${escapeHtml(zh ? '捨棄' : 'Discard')}</button>
    </div>
  </article>`).join('');
  return `<section class="drafts-drawer" aria-label="${escapeHtml(zh ? '草稿清單' : 'Drafts')}">${items}</section>`;
}
