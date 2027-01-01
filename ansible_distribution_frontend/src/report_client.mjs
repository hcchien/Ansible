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

// Match B1c, which uses Erlang's URI parser rather than the browser URL parser.
// Keep isReportHttpUrl unchanged for displaying existing moderation links.
function serverSourceUrlError(code, value) {
  if (value == null) return null;
  if (typeof value !== 'string') return 'misinfo.url.error';
  const url = value.trim();
  if (!url) return null;
  if (code !== MISINFO) return 'misinfo.url.error';
  if (/[\s\\\u0000-\u001f\u007f]/.test(url)) return 'misinfo.url.error';
  const match = /^https?:\/\/([^/?#]*)([^?#]*)(?:\?[^#]*)?(?:#.*)?$/i.exec(url);
  if (!match) return 'misinfo.url.error';
  const authority = match[1];
  const rest = url.slice(url.indexOf('://') + 3 + authority.length);
  const part = /^[A-Za-z0-9._~!$&'()*+,;=:@%/?-]*$/;
  if (rest.split('#').length > 2 || !part.test(rest.replace('#', ''))) return 'misinfo.url.error';
  const at = authority.split('@');
  if (at.length > 2) return 'misinfo.url.error';
  if (at.length === 2 && !/^[A-Za-z0-9._~!$&'()*+,;=:%-]*$/.test(at[0])) return 'misinfo.url.error';
  const hostPort = at[at.length - 1];
  if (hostPort.startsWith('[')) {
    const ipv6 = /^\[([0-9A-Fa-f:.]+)\](?::[0-9]*)?$/.exec(hostPort);
    if (!ipv6 || !ipv6[1].includes(':')) return 'misinfo.url.error';
    try {
      if (!new URL('http://[' + ipv6[1] + ']/').hostname) return 'misinfo.url.error';
    } catch {
      return 'misinfo.url.error';
    }
  } else {
    const host = /^([A-Za-z0-9._~!$&'()*+,;=%-]+)(?::[0-9]*)?$/.exec(hostPort);
    if (!host) return 'misinfo.url.error';
  }
  if (reportLength(url) > 2048) return 'url.long';
  return null;
}

// International links are converted to the ASCII form accepted by B1c.
// The dialog keeps the text exactly as the user entered it.
function normalizedSourceUrl(value) {
  if (typeof value !== 'string') return value;
  const url = value.trim();
  if (!/[^\u0000-\u007f]/.test(url) || !isReportHttpUrl(url)) return url;
  try { return new URL(url).href; } catch { return url; }
}

export function reportSourceUrlError(code, value) {
  if (typeof value !== 'string') return serverSourceUrlError(code, value);
  const url = value.trim();
  if (code !== MISINFO) return serverSourceUrlError(code, url);
  const normalized = normalizedSourceUrl(url);
  const error = serverSourceUrlError(code, normalized);
  if (reportLength(url) > 2048) {
    // Match the server: malformed URLs return the same invalid_source_url code.
    return error ?? 'url.long';
  }
  return error;
}

function allowedSignals(code) {
  return Object.prototype.hasOwnProperty.call(REPORT_SIGNALS, code) ? REPORT_SIGNALS[code] : [];
}

export function validReportSignals(code, signals) {
  if (signals == null) return true;
  if (!Array.isArray(signals)) return false;
  const allowed = allowedSignals(code);
  return signals.length <= allowed.length &&
    signals.every((signal) => typeof signal === 'string' && allowed.includes(signal));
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
  // Drafts are stored per category; only misinformation displays a source link.
  if (code === MISINFO) {
    const error = reportSourceUrlError(code, draft.sourceUrl);
    if (error) errors.sourceUrl = error;
  }
  if (!validReportSignals(code, draft.signals)) {
    errors.signals = 'error.signals';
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
  const signals = draft.signals;
  if (REPORT_SIGNALS[code] || (signals != null && (!Array.isArray(signals) || signals.length))) {
    // Preserve invalid values so submission rejects them instead of dropping them.
    request.signals = validReportSignals(code, signals)
      ? allowedSignals(code).filter((signal) => (signals ?? []).includes(signal))
      : (Array.isArray(signals) ? [...signals] : signals);
  }
  if (code === MISINFO) {
    request.sourceUrl = typeof draft.sourceUrl === 'string' ? draft.sourceUrl.trim() || null : (draft.sourceUrl ?? null);
  }
  return request;
}

export function reportError(code, status, extra = {}) {
  return Object.assign(new Error(code), { code, status }, extra);
}

export const REPORT_TOTAL_NOTE_LIMIT = 2000;

// Temporary compatibility only: Backends before B1c ignore source_url and signals.
// Remove after every deployed Backend supports structured report details.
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

// B1c receipts and older receipts look identical. The following validation-only
// request cannot create a report: its reason and signals are always invalid.
// It contains none of the user's private report details.
export const REPORT_DETAILS_PROBE = '__elix_report_details_probe__';

// The lazy dialog bundles its own copy of this module, so attach the guard
// to the request itself. Symbol properties are not included in JSON.
const submissionGuard = Symbol.for('elix.report.submitGuard');

export function setReportSubmitGuard(request, guard) {
  Object.defineProperty(request, submissionGuard, { value: guard, configurable: true });
}

async function errorForResponse(response, data) {
  return new RelayApiError(data?.error ?? 'request failed with HTTP ' + response.status, {
    status: response.status,
    code: data?.error,
    detail: data?.detail,
    body: data,
    retryAfter: response.headers?.get?.('retry-after') ?? undefined,
  });
}

export async function submitPlatformReport(request, { relayBaseUrl = '', fetchImpl = globalThis.fetch } = {}) {
  const target = wireTarget(request);
  if (target.entity_type === 'profile' && request.reasonCode === MISINFO) {
    throw reportError('invalid_reason_code', 422);
  }

  const urlError = reportSourceUrlError(request.reasonCode, request.sourceUrl);
  if (urlError) throw reportError('invalid_source_url', 422);
  if (!validReportSignals(request.reasonCode, request.signals)) {
    throw reportError('invalid_signals', 422);
  }
  const sourceUrl = typeof request.sourceUrl === 'string' ? normalizedSourceUrl(request.sourceUrl) : '';
  const signals = allowedSignals(request.reasonCode).filter((signal) => (request.signals ?? []).includes(signal));
  const hasDetails = Boolean(sourceUrl || signals.length);

  const body = {
    event_type: 'report_content',
    ...target,
    reason_code: request.reasonCode,
  };
  if (request.note) body.note = request.note;
  if (sourceUrl) body.source_url = sourceUrl;
  if (signals.length) body.signals = signals;

  const boardEntry = expectedReportReviewer(request) === 'board';
  const path = boardEntry ? '/api/v1/forum-host/web/reports' : '/api/v3/safety/reports';
  const payload = boardEntry ? {
    target_kind: target.entity_type,
    target_ref: target.entity_id,
    board_id: request.boardId ?? '',
    reason_code: request.reasonCode,
    note: request.note || null,
  } : body;

  const base = relayBaseUrl ? trimTrailingSlash(relayBaseUrl) : '';
  const url = !base || base === globalThis.location?.origin
    ? path
    : base + path;
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 20000);

  async function post(data) {
    const response = await fetchImpl(url, {
      method: 'POST',
      credentials: 'same-origin',
      headers: { 'Content-Type': 'application/json', accept: 'application/json' },
      body: JSON.stringify(data),
      signal: controller.signal,
    });
    let parsed = null;
    try { parsed = await response.json(); } catch (error) {
      if (controller.signal.aborted) throw error;
    }
    return { response, data: parsed };
  }

  try {
    if (hasDetails && !boardEntry) {
      // Check for every detailed submission so a rollback cannot silently lose data.
      let structured = false;
      try {
        const probe = await post({
          event_type: 'report_content',
          ...target,
          reason_code: REPORT_DETAILS_PROBE,
          signals: REPORT_DETAILS_PROBE,
        });
        structured = probe.response.status === 422 && probe.data?.error === 'invalid_signals';
        if ([401, 403, 429].includes(probe.response.status)) {
          throw await errorForResponse(probe.response, probe.data);
        }
      } catch (error) {
        if (controller.signal.aborted || error instanceof RelayApiError) throw error;
        // An unknown or unreachable capability falls back to the format both versions store.
      }
      if (!structured) {
        const legacy = serializeReportNote({ ...request, sourceUrl, signals });
        if (legacy.truncated) throw reportError('legacy_report_details_too_long', 422);
        delete payload.source_url;
        delete payload.signals;
        if (legacy.note) payload.note = legacy.note;
        else delete payload.note;
      }
    }
    request[submissionGuard]?.();
    if (controller.signal.aborted) throw new Error('report_timeout');
    const { response, data } = await post(payload);
    if (!response.ok) throw await errorForResponse(response, data);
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
