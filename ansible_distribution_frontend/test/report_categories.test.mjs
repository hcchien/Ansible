import assert from 'node:assert/strict';
import { createForumDataAdapter } from '../src/forum_data_adapter.mjs';
import { renderPageBody } from '../src/forum_page_renderers.mjs';
import { buildAppViewModel, PAGE_IDS } from '../src/state_model.mjs';
import { groupReportsByBoard, normalizeReport, REPORT_REASON_CODES } from '../src/moderation_model.mjs';
import { reasonCodeLabel, publicReasonLabel } from '../src/forum_ui_text.mjs';
import { getTranslationKeys, setCurrentLocale, t } from '../src/web_i18n.mjs';
import {
  AUTOMATED, MISINFO, buildReportRequest, parseReportRetryAfter, reportGroups,
  serializeReportNote, submitPlatformReport, validateReportInput,
} from '../src/report_client.mjs';

setCurrentLocale('zh-Hant');
for (const code of [MISINFO, AUTOMATED]) {
  assert.equal(publicReasonLabel(code), reasonCodeLabel('other'));
  assert.notEqual(publicReasonLabel(code), reasonCodeLabel(code));
}
const session = { authenticated: true, subjectDid: 'did:elix:reporter', trustTier: 'basic_web', scopes: [] };
const thread = { kind: 'thread', ref: 't-1', boardId: 'general', authorDid: 'did:elix:author' };
const reply = { kind: 'post', ref: 'p-1', boardId: 'general' };
const profile = { kind: 'profile', ref: 'did:elix:author', boardId: '' };
let next = 201;
let override = null;
const calls = [];
const fetchImpl = async (url, options) => {
  const body = JSON.parse(options.body);
  calls.push({ url, options, body });
  if (override) { const response = override; override = null; return response; }
  if (url === '/api/v1/forum-host/web/reports') {
    return new Response(JSON.stringify({ report: {
      id: 7, target_kind: body.target_kind, target_ref: body.target_ref,
      board_id: body.board_id, reason_code: body.reason_code, status: 'open', reviewer: 'board',
    } }), { status: next });
  }
  return new Response(JSON.stringify({ event: {
    id: 7, event_type: 'report_content', target_kind: body.entity_type,
    target_ref: body.entity_type + ':' + body.entity_id, reason_code: body.reason_code,
    status: 'open', reviewer: [MISINFO, AUTOMATED].includes(body.reason_code) ? 'platform' : 'board',
  } }), { status: next });
};
const adapter = createForumDataAdapter({ relayBaseUrl: '', fetchImpl, storage: null });
const send = (target, code, draft = {}) => adapter.submitCategorizedReport(buildReportRequest(target, code, draft), session);

for (const code of [...REPORT_REASON_CODES, MISINFO, AUTOMATED]) {
  const receipt = await send(reply, code, { note: code === 'other' ? 'details' : '' });
  const { url, options, body } = calls.at(-1);
  const isNew = [MISINFO, AUTOMATED].includes(code);
  assert.equal(url, isNew ? '/api/v3/safety/reports' : '/api/v1/forum-host/web/reports');
  assert.equal(options.method, 'POST');
  assert.equal(options.credentials, 'same-origin');
  assert.equal(new Headers(options.headers).get('content-type'), 'application/json');
  assert.equal(new Headers(options.headers).has('authorization'), false);
  if (isNew) {
    assert.equal(body.event_type, 'report_content');
    assert.equal(body.entity_type, 'post');
    assert.equal(body.entity_id, 'p-1');
  } else {
    assert.equal(body.target_kind, 'post');
    assert.equal(body.target_ref, 'p-1');
    assert.equal(body.board_id, 'general');
  }
  assert.equal(body.reason_code, code);
  assert.equal(body.reporter_did, undefined);
  assert.equal(body.subject_did, undefined);
  assert.equal(receipt.duplicate, false);
  assert.equal(receipt.targetKind, 'post');
  assert.equal(receipt.targetRef, 'p-1');
  assert.equal(receipt.reviewer, [MISINFO, AUTOMATED].includes(code) ? 'platform' : 'board');
}
next = 200;
assert.equal((await send(thread, MISINFO)).duplicate, true);
next = 201;
assert.equal((await send(thread, AUTOMATED)).duplicate, false);
assert.equal(calls.at(-1).body.entity_id, 't-1');

await send(profile, AUTOMATED);
assert.equal(calls.at(-1).body.entity_type, 'profile');
assert.equal(calls.at(-1).body.entity_id, profile.ref);
await send({ ...thread, accountEntry: true }, 'impersonation');
assert.equal(calls.at(-1).body.entity_type, 'profile');
assert.equal(calls.at(-1).body.entity_id, thread.authorDid);
await send({ ...reply, accountEntry: true, anonymous: true, authorDid: 'did:elix:hidden' }, 'spam');
assert.equal(calls.at(-1).body.target_kind, 'post');
assert.equal(JSON.stringify(calls.at(-1).body).includes('did:elix:hidden'), false);

const profileCodes = reportGroups(profile).flatMap(([, codes]) => codes);
assert.equal(profileCodes.includes(MISINFO), false);
assert.equal(profileCodes.includes('off_topic'), false);
assert.equal(validateReportInput(profile, MISINFO, {}).reason, 'error.categoryRequired');
const before = calls.length;
await assert.rejects(submitPlatformReport(
  { targetKind: 'profile', targetRef: profile.ref, reasonCode: MISINFO }, { fetchImpl }),
  (error) => error.status === 422 && error.code === 'invalid_reason_code');
await assert.rejects(adapter.submitCategorizedReport(buildReportRequest(thread, 'spam', {}), null));
assert.equal(calls.length, before);

for (const [status, error, headers, extra] of [
  [403, 'invalid_origin', {}, {}],
  [422, 'invalid_reason_code', {}, {}],
  [429, 'report_rate_limited', { 'retry-after': '12' }, {}],
  [429, 'report_rate_limited', {}, { retry_after_ms: 3000 }],
  [401, 'native_session_required', {}, {}],
]) {
  override = new Response(JSON.stringify({ error, ...extra }), { status, headers });
  const count = calls.length;
  await assert.rejects(send(thread, MISINFO), (caught) => {
    assert.equal(caught.status, status);
    assert.equal(caught.code, error);
    if (headers['retry-after']) assert.equal(parseReportRetryAfter(caught), 12000);
    if (extra.retry_after_ms) assert.equal(parseReportRetryAfter(caught), 3000);
    return true;
  });
  assert.equal(calls.length, count + 1, 'no automatic retry or fallback to another queue');
}
override = new Response(JSON.stringify({ event: {
  id: 9, target_kind: 'thread', target_ref: 'thread:other', reason_code: MISINFO, reviewer: 'platform',
} }), { status: 201 });
assert.notEqual((await send(thread, MISINFO)).targetRef, 't-1');

assert.deepEqual(validateReportInput(thread, MISINFO, {}), {});
assert.deepEqual(validateReportInput(thread, AUTOMATED, {}), {});
assert.equal(validateReportInput(thread, 'other', { note: '   ' }).note, 'other.error');
assert.equal(validateReportInput(thread, MISINFO, { note: '字'.repeat(301) }).note, 'note.error');
for (const url of ['javascript:alert(1)', 'ftp://example.com', 'https://', 'http:example.com', 'https://exa mple.com', 'https:///example.com']) {
  assert.equal(validateReportInput(thread, MISINFO, { sourceUrl: url }).sourceUrl, 'misinfo.url.error', url);
}
assert.deepEqual(validateReportInput(thread, MISINFO, { sourceUrl: '  https://example.com/a  ' }), {});

const details = { note: '  說明  ', sourceUrl: ' https://example.com/a ', signals: ['outdated', 'inaccurate'] };
assert.deepEqual(buildReportRequest(thread, MISINFO, details).signals, ['inaccurate', 'outdated']);
await send(thread, MISINFO, details);
assert.equal(calls.at(-1).body.signals, undefined);
assert.equal(calls.at(-1).body.source_url, undefined);
assert.match(calls.at(-1).body.note, /https:\/\/example\.com\/a/);
assert.match(calls.at(-1).body.note, /與事實不符/);
assert.match(calls.at(-1).body.note, /說明/);
await send(thread, 'spam', details);
assert.equal(calls.at(-1).body.note, '說明');

const long = { note: '尾端說明', sourceUrl: 'https://example.com/' + 'a'.repeat(2020), signals: ['inaccurate'] };
const serialized = serializeReportNote(buildReportRequest(thread, MISINFO, long));
assert.equal(serialized.truncated, true);
assert.equal(Array.from(serialized.note).length, 2000);
await send(thread, MISINFO, long);
assert.equal(calls.at(-1).body.note, serialized.note);

const vm = (page, forum, viewer = session) => buildAppViewModel({
  route: { pageId: PAGE_IDS[page], params: page === 'profile' ? { did: profile.ref } : {} },
  session: viewer,
  forum: { board: { id: 'general', slug: 'general' }, ...forum },
});
const entryTags = (html) => [...html.matchAll(/<button[^>]*data-action="open-report"[^>]*>/g)].map((m) => m[0]);
const threadData = {
  id: 't-1', title: 'Original', body: '<script>unsafe<\/script>', authorDid: 'did:elix:author',
  posts: [
    { id: 'p-1', body: 'Reply', authorDid: 'did:elix:second' },
    { id: 'p-own', body: 'Mine', authorDid: session.subjectDid },
  ],
};
let html = renderPageBody(vm('thread', { thread: threadData, communityNotes: [{ id: 'n1', body: 'Public context' }] }));
const entries = entryTags(html);
assert.equal(entries.length, 2);
assert.match(entries[0], /data-target-ref="t-1"/);
assert.match(entries[0], /data-report-context="true"/);
assert.match(entries[1], /data-target-kind="post" data-target-ref="p-1"/);
assert.doesNotMatch(entries[1], /data-report-context/);
assert.doesNotMatch(html, /<script>unsafe<\/script>/);

html = renderPageBody(vm('thread', { thread: { ...threadData, anonymous: true, authorDisplayName: 'Hidden name', posts: [] } }));
assert.match(entryTags(html)[0], /data-report-anonymous="true"/);
assert.doesNotMatch(entryTags(html)[0], /Hidden name|did:elix:author/);
html = renderPageBody(vm('thread', { thread: threadData }, { authenticated: false }));
assert.equal(entryTags(html).length, 3);

html = renderPageBody(vm('profile', { profile: { did: profile.ref, displayName: 'Author' } }));
assert.match(html, /class="profile-report-menu"/);
assert.match(html, /data-report-account="true"/);
html = renderPageBody(vm('profile', { profile: { did: session.subjectDid, displayName: 'Me' } }));
assert.doesNotMatch(html, /class="profile-report-menu"/);
html = renderPageBody(vm('profile', { profile: { did: profile.ref, unavailable: true } }));
assert.doesNotMatch(html, /class="profile-report-menu"/);

// Queue ids are independent across reviewers. P12 is hidden from board moderators.
const boardReports = [
  normalizeReport({ id: 7, board_id: 'general', target_kind: 'thread', target_ref: 't-1', reason_code: 'spam', reviewer: 'board' }),
  normalizeReport({ id: 8, board_id: 'general', target_kind: 'thread', target_ref: 't-1', reason_code: MISINFO, reviewer: 'platform', note: 'secret platform case' }),
];
const admin = { ...session, canReviewSafety: true };
const moderation = { moderation: {
  status: 'moderator', reportGroups: groupReportsByBoard(boardReports), auditActions: [],
  safety: { open: 1, cases: [
    { id: 7, reviewer: 'platform', status: 'open', event_type: 'report_content',
      target_ref: 'thread:t-1', reason_code: MISINFO, can_remove: true, source_url: 'javascript:alert(1)' },
    { id: 9, reviewer: 'platform', status: 'dismissed', event_type: 'report_content',
      target_ref: 'thread:t-1', reason_code: AUTOMATED },
  ] },
} };
html = renderPageBody(vm('moderation', moderation, admin));
for (const value of ['data-case-key="platform:7"', 'data-case-key="board:7"', '疑似假資訊', '疑似自動化或 AI 帳號']) {
  assert.ok(html.includes(value), value);
}
const options = [...html.matchAll(/<option value="([^"]+)"/g)].map((m) => m[1]);
assert.equal(options.includes(MISINFO), false);
assert.equal(options.includes(AUTOMATED), false);
assert.doesNotMatch(html, /javascript:alert/);
const article = (key) => {
  const start = html.indexOf('data-case-key="' + key + '"');
  return html.slice(start, html.indexOf('</article>', start));
};
assert.match(article('board:7'), /data-action="moderation-action"/);

for (const viewer of [session, admin]) {
  const rendered = renderPageBody(vm('moderation', moderation, viewer));
  assert.doesNotMatch(rendered, /secret platform case/);
  assert.doesNotMatch(rendered, /data-case-key="platform:8"/);
}
const moderatorHtml = renderPageBody(vm('moderation', moderation, session));
assert.doesNotMatch(moderatorHtml, /safety-queue|safety-case|疑似假資訊|疑似自動化或 AI 帳號/);
assert.match(moderatorHtml, /data-case-key="board:7"/);

const legacyHtml = renderPageBody(vm('moderation', { moderation: {
  status: 'moderator', auditActions: [],
  reportGroups: groupReportsByBoard([normalizeReport({
    id: 10, board_id: 'general', target_kind: 'thread', target_ref: 't-1', reason_code: AUTOMATED, reviewer: 'board',
  })]),
} }));
assert.match(legacyHtml, /data-public-report-reason/);

for (const kind of ['note', 'murmur', 'context_note']) {
  const receipt = await submitPlatformReport({
    targetKind: kind, targetRef: 'n-1', reasonCode: MISINFO,
  }, { fetchImpl: async () => new Response(JSON.stringify({ event: {
    id: 42, target_kind: 'content', target_ref: kind + ':n-1',
    event_type: 'report_content', reason_code: MISINFO, reviewer: 'platform',
  } }), { status: 201 }) });
  assert.equal(receipt.targetKind, kind);
  assert.equal(receipt.targetRef, 'n-1');
}

const moderationCalls = [];
const moderationAdapter = createForumDataAdapter({
  relayBaseUrl: '', storage: null,
  fetchImpl: async (url) => {
    moderationCalls.push(String(url));
    return new Response(JSON.stringify({
      reports: [
        { id: 1, board_id: 'general', target_kind: 'thread', target_ref: 't-1', reason_code: 'spam', reviewer: 'board' },
        { id: 2, board_id: 'general', target_kind: 'thread', target_ref: 't-1', reason_code: MISINFO, reviewer: 'platform' },
      ],
      actions: [],
    }), { status: 200, headers: { 'content-type': 'application/json' } });
  },
});
assert.equal(reasonCodeLabel('future_code'), '其他原因');

const loadedModeration = await moderationAdapter.loadModerationConsole({ sessionViewModel: session });
assert.deepEqual(loadedModeration.moderation.reportGroups.flatMap((g) => g.reports.map((r) => r.id)), [1]);
assert.equal(loadedModeration.moderation.safety, undefined);
assert.equal(moderationCalls.some((u) => u.includes('/api/v3/safety/')), false);

assert.equal(t('report.u3.success.timeline', {}, 'zh-Hant'), '檢舉通常會在一週內審查。');
assert.equal(t('report.u3.success.timeline', {}, 'en'), 'Reports are usually reviewed within a week.');
for (const locale of ['zh-Hant', 'en']) {
  for (const key of ['report.u3.success.feedback']) {
    assert.match(t(key, {}, locale), locale === 'en' ? /don't share the outcome/ : /不會個別回覆審查結果/);
  }
}
for (const locale of ['zh-Hant', 'en']) {
  for (const key of getTranslationKeys(locale).filter((k) => k.startsWith('report.') || k.startsWith('reason.'))) {
    const value = t(key, {}, locale);
    assert.notEqual(value, key);
    assert.doesNotMatch(value, /SMS|phone number|手機|門號|簡訊/i, key);
    assert.doesNotMatch(value, /we(?:'ll| will) (?:let you know|notify|contact)|會通知你|將通知你|通知您|我們會回覆/i, key);
  }
}
setCurrentLocale('zh-Hant');
console.log('ok - report categories');
