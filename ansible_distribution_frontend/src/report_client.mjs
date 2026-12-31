import { RelayApiError, trimTrailingSlash } from './relay_api_client.mjs';
import { t } from './web_i18n.mjs';


export const MISINFO = 'suspected_misinformation';
export const AUTOMATED = 'suspected_automated_or_ai_account';
export const PLATFORM_REPORT_REASONS = Object.freeze([MISINFO, AUTOMATED]);

export const REPORT_SIGNALS = Object.freeze({
  [MISINFO]: Object.freeze(['inaccurate', 'outdated', 'misleading', 'unsourced']),
  [AUTOMATED]: Object.freeze([
    'high_frequency',
    'repeated_content',
    'irrelevant_replies',
    'similar_across_accounts',
    'external_link_flood',
    'appears_automated',
  ]),
});

export function isAccountReport(target) {
  return target?.kind === 'profile' || Boolean(target?.accountEntry);
}

export function reportGroups(target) {
  if (isAccountReport(target)) {
    return [
      ['group.account', [AUTOMATED, 'impersonation', 'harassment', 'spam']],
      ['group.other', ['illegal_content', 'other']],
    ];
  }
  return [
    ['group.info', [MISINFO, AUTOMATED]],
    ['group.behavior', ['harassment', 'impersonation', 'spam', 'illegal_content', 'off_topic']],
    ['cat.other', ['other']],
  ];
}

export function reportLength(value) {
  return Array.from(String(value ?? '')).length;
}

export function noteLimit(code) {
  return PLATFORM_REPORT_REASONS.includes(code) ? 300 : 2000;
}

export function isReportHttpUrl(value) {
  const url = String(value ?? '').trim();
  if (!/^https?:\/\//i.test(url)) return false;
  if (!/^https?:\/\/[^/?#\s\\]/i.test(url)) return false;
  if (/[\s\\\u0000-\u001f\u007f]/.test(url)) return false;
  try {
    const parsed = new URL(url);
    return (parsed.protocol === 'http:' || parsed.protocol === 'https:') && Boolean(parsed.hostname);
  } catch {
    return false;
  }
}

export function validateReportInput(target, code, draft = {}) {
  const errors = {};
  if (!reportGroups(target).some(([, codes]) => codes.includes(code))) {
    errors.reason = 'error.categoryRequired';
    return errors;
  }
  const note = String(draft.note ?? '');
  if (code === 'other' && !note.trim()) errors.note = 'other.error';
  else if (reportLength(note.trim()) > noteLimit(code)) {
    errors.note = PLATFORM_REPORT_REASONS.includes(code) ? 'note.error' : 'note.long';
  }
  if (code === MISINFO) {
    const url = String(draft.sourceUrl ?? '').trim();
    if (url && !isReportHttpUrl(url)) errors.sourceUrl = 'misinfo.url.error';
    else if (url.length > 2048) errors.sourceUrl = 'url.long';
  }
  if ((draft.signals ?? []).some((signal) => !(REPORT_SIGNALS[code] ?? []).includes(signal))) {
    errors.signals = 'error.field';
  }
  return errors;
}

export function buildReportRequest(target, code, draft) {
  const request = {
    targetKind: target.kind,
    targetRef: String(target.ref ?? ''),
    boardId: target.boardId ?? '',
    reasonCode: code,
    note: String(draft.note ?? '').trim() || null,
    accountEntry: isAccountReport(target),
    anonymous: Boolean(target.anonymous),
    ...(isAccountReport(target) && !target.anonymous && target.authorDid
      ? { authorDid: target.authorDid } : {}),
  };
  if (REPORT_SIGNALS[code]) {
    request.signals = REPORT_SIGNALS[code].filter((signal) => (draft.signals ?? []).includes(signal));
  }
  if (code === MISINFO) {
    request.sourceUrl = String(draft.sourceUrl ?? '').trim() || null;
  }
  return request;
}

export function reportError(code, status, extra = {}) {
  return Object.assign(new Error(code), { code, status }, extra);
}

export const REPORT_TOTAL_NOTE_LIMIT = 2000;

// TODO(B1c): Send source_url and signals as separate structured private fields
// when Backend supports them. Until then, serialize them into the private note.
export function serializeReportNote(request) {
  const lines = [];
  if (request.reasonCode === MISINFO && request.sourceUrl) {
    lines.push(t('report.u3.serial.source') + ': ' + request.sourceUrl);
  }
  if (request.signals?.length) {
    const prefix = request.reasonCode === MISINFO ? 'misinfo.' : 'ai.';
    lines.push(t('report.u3.serial.signals') + ': ' +
      request.signals.map((signal) => t('report.u3.' + prefix + signal)).join(', '));
  }
  if (request.note) {
    lines.push(lines.length ? t('report.u3.serial.note') + ': ' + request.note : request.note);
  }
  const characters = Array.from(lines.join('\n'));
  const truncated = characters.length > REPORT_TOTAL_NOTE_LIMIT;
  let note = characters.slice(0, REPORT_TOTAL_NOTE_LIMIT).join('');
  return { note: note || null, truncated, length: characters.length };
}

function wireTarget(request) {
  if (
    request.accountEntry &&
    request.targetKind !== 'profile' &&
    !request.anonymous &&
    request.authorDid
  ) {
    return { entity_type: 'profile', entity_id: String(request.authorDid) };
  }
  return { entity_type: request.targetKind, entity_id: String(request.targetRef) };
}

// U3 §2.2: new categories always go to P12. Original categories keep the
// existing Web board entry; accounts without a board target use P12.
export function expectedReportReviewer(request) {
  if (PLATFORM_REPORT_REASONS.includes(request.reasonCode)) return 'platform';
  return ['thread', 'post', 'context_note'].includes(wireTarget(request).entity_type)
    ? 'board' : 'platform';
}

export async function submitPlatformReport(request, { relayBaseUrl = '', fetchImpl = globalThis.fetch } = {}) {
  const target = wireTarget(request);
  if (target.entity_type === 'profile' && request.reasonCode === MISINFO) {
    throw reportError('invalid_reason_code', 422);
  }
  const body = {
    event_type: 'report_content',
    ...target,
    reason_code: request.reasonCode,
  };
  const { note } = serializeReportNote(request);
  if (note) body.note = note;
  const boardEntry = expectedReportReviewer(request) === 'board';
  const path = boardEntry ? '/api/v1/forum-host/web/reports' : '/api/v3/safety/reports';
  const payload = boardEntry ? {
    target_kind: target.entity_type,
    target_ref: target.entity_id,
    board_id: request.boardId ?? '',
    reason_code: request.reasonCode,
    note: note || null,
  } : body;

  const base = relayBaseUrl ? trimTrailingSlash(relayBaseUrl) : '';
  const url = !base || base === globalThis.location?.origin
    ? path
    : base + path;
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 20000);
  try {
    const response = await fetchImpl(url, {
      method: 'POST',
      credentials: 'same-origin',
      headers: { 'Content-Type': 'application/json', accept: 'application/json' },
      body: JSON.stringify(payload),
      signal: controller.signal,
    });
    let data = null;
    try { data = await response.json(); } catch (error) {
      if (controller.signal.aborted) throw error;
    }
    if (!response.ok) {
      throw new RelayApiError(data?.error ?? 'request failed with HTTP ' + response.status, {
        status: response.status,
        code: data?.error,
        detail: data?.detail,
        body: data,
        retryAfter: response.headers?.get?.('retry-after') ?? undefined,
      });
    }
    const event = boardEntry ? data?.report : data?.event;
    if (!event || (response.status !== 201 && response.status !== 200)) return null;
    const wireKind = target.entity_type;
    // Relay groups personal and context content under "content" for safety events.
    const receiptKind = !boardEntry && ['murmur', 'note', 'context_note'].includes(wireKind)
      ? 'content' : wireKind;
    const matches = event.target_kind === receiptKind &&
      String(event.target_ref) === (boardEntry ? target.entity_id : wireKind + ':' + target.entity_id) &&
      (event.event_type === undefined || event.event_type === 'report_content');
    return {
      id: event.id,
      reasonCode: event.reason_code,
      targetKind: matches ? request.targetKind : String(event.target_kind ?? ''),
      targetRef: matches ? request.targetRef : String(event.target_ref ?? ''),
      reviewer: event.reviewer,
      duplicate: response.status === 200,
    };
  } finally {
    clearTimeout(timer);
  }
}

export function createReportClient(options = {}) {
  return async function submit(request, sessionViewModel) {
    if (!sessionViewModel?.authenticated) throw reportError('sign_in_required', 401);
    return submitPlatformReport(request, options);
  };
}

export function parseReportRetryAfter(error, now = Date.now()) {
  const body = error?.body ?? {};
  const detail = error?.detail ?? body.detail ?? {};
  const candidates = [
    error?.retryAfterMs,
    body.retry_after_ms,
    detail?.retry_after_ms,
  ];
  for (const value of candidates) {
    if (typeof value === 'number' && Number.isFinite(value) && value > 0) return value;
  }
  const header = error?.retryAfter;
  if (header !== undefined && header !== null && String(header).trim() !== '') {
    const seconds = Number(header);
    if (Number.isFinite(seconds)) return seconds > 0 ? seconds * 1000 : 0;
    const date = Date.parse(header);
    if (Number.isFinite(date)) return Math.max(0, date - now);
  }
  return 0;
}
