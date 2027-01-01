import assert from 'node:assert/strict';
import {
  MISINFO, AUTOMATED, REPORT_SIGNALS, REPORT_DETAILS_PROBE,
  buildReportRequest, submitPlatformReport, validateReportInput, createReportClient,
} from '../src/report_client.mjs';
import { createReportDialog } from '../src/report_dialog.mjs';
import { setCurrentLocale, t } from '../src/web_i18n.mjs';

setCurrentLocale('zh-Hant');
const thread = { kind: 'thread', title: 'Thread', ref: 't-1', boardId: 'general' };
const json = (data, status = 200) => new Response(JSON.stringify(data), { status });

function backend(mode = 'new', result = null) {
  const calls = [];
  const stored = [];
  const fetchImpl = async (url, options) => {
    const body = JSON.parse(options.body);
    calls.push({ url, options, body });
    if (body.reason_code === REPORT_DETAILS_PROBE) {
      assert.equal(body.note, undefined);
      assert.equal(body.source_url, undefined);
      if (mode === 'network') throw new TypeError('offline');
      if (mode === '401') return json({ error: 'native_session_required' }, 401);
      if (mode === '403') return json({ error: 'invalid_origin' }, 403);
      if (mode === '429') return json({ error: 'report_rate_limited', retry_after_ms: 1000 }, 429);
      if (mode === 'new' || mode === 'reject') return json({ error: 'invalid_signals' }, 422);
      return json({ error: 'invalid_reason_code' }, 422);
    }
    if (result) return json(result.body, result.status);
    if (url === '/api/v1/forum-host/web/reports') {
      stored.push(body);
      return json({ report: { id: 2, target_kind: body.target_kind, target_ref: body.target_ref,
        reason_code: body.reason_code, reviewer: 'board' } }, 201);
    }
    // The production Backend before B1c stores only the free-form note.
    stored.push(mode === 'old' || mode === 'network'
      ? { ...body, source_url: undefined, signals: undefined }
      : body);
    return json({ event: { id: 1, event_type: 'report_content', target_kind: body.entity_type,
      target_ref: body.entity_type + ':' + body.entity_id, reason_code: body.reason_code,
      reviewer: 'platform' } }, 201);
  };
  return { calls, stored, fetchImpl, submit: request => submitPlatformReport(request, { fetchImpl }) };
}

const details = { note: '  我自己的說明  ', sourceUrl: '  https://example.org/source?q=1#part  ', signals: ['outdated', 'inaccurate'] };
{
  const b = backend();
  const receipt = await b.submit(buildReportRequest(thread, MISINFO, details));
  assert.equal(receipt.id, 1);
  assert.equal(b.calls.length, 2);
  assert.equal(b.calls[1].url, '/api/v3/safety/reports');
  assert.equal(b.calls[1].options.credentials, 'same-origin');
  assert.deepEqual(b.calls[1].body, {
    event_type: 'report_content', entity_type: 'thread', entity_id: 't-1',
    reason_code: MISINFO, note: '我自己的說明',
    source_url: 'https://example.org/source?q=1#part', signals: ['inaccurate', 'outdated'],
  });
}
for (const code of [MISINFO, AUTOMATED]) {
  for (const signal of REPORT_SIGNALS[code]) {
    const b = backend();
    await b.submit(buildReportRequest(thread, code, { signals: [signal] }));
    assert.deepEqual(b.stored[0].signals, [signal]);
    assert.equal(Object.hasOwn(b.stored[0], 'note'), false);
    assert.equal(Object.hasOwn(b.stored[0], 'source_url'), false);
  }
  const b = backend();
  await b.submit(buildReportRequest(thread, code, { note: 'only note', signals: [], sourceUrl: '' }));
  assert.equal(b.calls.length, 1, 'no capability check without additional details');
  assert.deepEqual(b.stored[0], {
    event_type: 'report_content', entity_type: 'thread', entity_id: 't-1',
    reason_code: code, note: 'only note',
  });
}
{
  const b = backend();
  await b.submit(buildReportRequest(thread, 'spam', { note: details.note }));
  assert.equal(b.calls.length, 1);
  assert.equal(b.calls[0].url, '/api/v1/forum-host/web/reports');
  assert.equal(b.stored[0].note, '我自己的說明');
  assert.equal(b.stored[0].source_url, undefined);
}
{
  const b = backend();
  await b.submit({ targetKind: 'thread', targetRef: 't-1', reasonCode: MISINFO, sourceUrl: null, signals: null });
  assert.equal(b.calls.length, 1);
  await b.submit({ targetKind: 'thread', targetRef: 't-1', reasonCode: MISINFO, signals: ['inaccurate', 'inaccurate'] });
  assert.deepEqual(b.stored[1].signals, ['inaccurate']);
}
{
  const b = backend();
  await b.submit(buildReportRequest(thread, MISINFO, { sourceUrl: 'https://例子.台灣/路徑' }));
  assert.equal(b.stored[0].source_url, 'https://xn--fsqu00a.xn--kpry57d/%E8%B7%AF%E5%BE%91');
}

for (const url of ['http://example.com', 'HTTPS://example.com/a', 'http://localhost:8080', 'https://[::1]/a',
  'https://user@example.com', 'https://example.com/' + 'a'.repeat(2048 - 'https://example.com/'.length)]) {
  assert.deepEqual(validateReportInput(thread, MISINFO, { sourceUrl: url }), {}, url);
}
const badUrls = [
  'example.com', 'javascript:alert(1)', 'ftp://example.com', 'https://', 'http:example.com',
  'https:///example.com', 'https://:80', 'https://exa mple.com', 'https://example.com\\a',
  'https://example.com:abc', 'https://[bad]/', 'https://example.com/{a}', 'https://example.com#a#b',
  'https://user@@example.com', 'https://example.com/\u007f',
  'https://example.com/' + 'a'.repeat(2049 - 'https://example.com/'.length),
];
for (const sourceUrl of badUrls) {
  assert.ok(validateReportInput(thread, MISINFO, { sourceUrl }).sourceUrl, sourceUrl);
  const b = backend();
  await assert.rejects(b.submit(buildReportRequest(thread, MISINFO, { sourceUrl })), { code: 'invalid_source_url', status: 422 });
  assert.equal(b.calls.length, 0);
}
assert.equal(validateReportInput(thread, MISINFO, { sourceUrl: badUrls.at(-1) }).sourceUrl, 'url.long');
for (const code of [AUTOMATED, 'spam']) {
  const b = backend();
  await assert.rejects(b.submit({ targetKind: 'thread', targetRef: 't-1', reasonCode: code, sourceUrl: 'https://example.com' }),
    { code: 'invalid_source_url' });
  assert.equal(b.calls.length, 0);
}
for (const [code, signals] of [
  [MISINFO, ['high_frequency']], [AUTOMATED, ['inaccurate']], [MISINFO, ['unknown']],
  [MISINFO, 'inaccurate'], [MISINFO, [1]], ['spam', ['inaccurate']],
  [MISINFO, Array(5).fill('inaccurate')],
]) {
  assert.equal(validateReportInput(thread, code, { signals }).signals, 'error.signals');
  const b = backend();
  await assert.rejects(b.submit(buildReportRequest(thread, code, { signals })), { code: 'invalid_signals', status: 422 });
  assert.equal(b.calls.length, 0);
}

for (const mode of ['old', 'network']) {
  const b = backend(mode);
  const receipt = await b.submit(buildReportRequest(thread, MISINFO, details));
  assert.equal(receipt.id, 1);
  assert.equal(b.calls.length, 2);
  assert.ok(b.calls.every(call => call.url === '/api/v3/safety/reports'));
  assert.equal(b.stored[0].source_url, undefined);
  assert.equal(b.stored[0].signals, undefined);
  assert.match(b.stored[0].note, /https:\/\/example\.org\/source/);
  assert.match(b.stored[0].note, /與事實不符/);
  assert.match(b.stored[0].note, /已過時|過時/);
  assert.match(b.stored[0].note, /我自己的說明/);
}
{
  const b = backend('old');
  await b.submit(buildReportRequest(thread, AUTOMATED, { signals: ['appears_automated'] }));
  assert.match(b.stored[0].note, new RegExp(t('report.u3.ai.appears_automated')));

  const long = { note: '不能遺失', sourceUrl: 'https://example.com/' + 'a'.repeat(2020), signals: ['inaccurate'] };
  const old = backend('old');
  await assert.rejects(old.submit(buildReportRequest(thread, MISINFO, long)), { code: 'legacy_report_details_too_long' });
  assert.equal(old.stored.length, 0, 'legacy fallback must not truncate and lose input');

  const modern = backend('new');
  await modern.submit(buildReportRequest(thread, MISINFO, long));
  assert.equal(modern.stored[0].note, '不能遺失');
  assert.equal(modern.stored[0].source_url, long.sourceUrl);
}
for (const status of [401, 403, 429]) {
  const b = backend(String(status));
  await assert.rejects(b.submit(buildReportRequest(thread, MISINFO, details)), { status });
  assert.equal(b.calls.length, 1, 'authentication, origin and rate-limit errors stop submission');
}

// Minimal DOM for exercising the real dialog and its retained form state.
function dom() {
  const listeners = new WeakMap();
  class El {
    constructor(tag) {
      this.tagName = tag.toUpperCase();
      this.ownerDocument = doc;
      this.children = [];
      this.attributes = {};
      this.dataset = {};
      this.textContent = '';
      this._html = '';
      this.isConnected = true;
      listeners.set(this, new Map());
    }
    get innerHTML() { return this._html; }
    set innerHTML(value) {
      this._html = String(value);
      this.children = [];
      for (const m of this._html.matchAll(/<([a-z0-9]+)\b([^>]*)>/gi)) {
        const el = new El(m[1]);
        for (const a of m[2].matchAll(/([^\s=]+)(?:="([^"]*)")?/g)) el.setAttribute(a[1], a[2] ?? '');
        el.parentElement = this;
        if (el.tagName === 'TEXTAREA') {
          const end = this._html.indexOf('</textarea>', m.index + m[0].length);
          el.value = this._html.slice(m.index + m[0].length, end);
        }
        this.children.push(el);
      }
    }
    setAttribute(k, v) {
      this.attributes[k] = String(v);
      if (k === 'id') this.id = String(v);
      if (k === 'class') this.className = String(v);
      if (k === 'value') this.value = String(v);
      if (k.startsWith('data-')) this.dataset[k.slice(5).replace(/-([a-z])/g, (_, c) => c.toUpperCase())] = String(v);
    }
    getAttribute(k) { return this.attributes[k] ?? null; }
    removeAttribute(k) { delete this.attributes[k]; }
    append(...nodes) { for (const n of nodes) { n.parentElement = this; this.children.push(n); } }
    remove() {
      if (this.parentElement) this.parentElement.children = this.parentElement.children.filter(n => n !== this);
    }
    contains(el) { return el === this || this.children.some(n => n.contains(el)); }
    addEventListener(type, fn) { listeners.get(this).set(type, fn); }
    dispatch(type, extra = {}) { listeners.get(this).get(type)?.({ target: this, preventDefault() {}, ...extra }); }
    matches(selector) {
      return selector.split(',').some(part => {
        part = part.trim();
        if (part.startsWith('.')) return (this.className ?? '').split(/\s+/).includes(part.slice(1));
        if (part.startsWith('#')) return this.id === part.slice(1);
        const attrs = [...part.matchAll(/\[([^=\]]+)(?:="([^"]*)")?\]/g)];
        if (!attrs.length) return false;
        return attrs.every(([, k, v]) => {
          if (k === 'open') return Boolean(this.open);
          return Object.hasOwn(this.attributes, k) && (v === undefined || this.attributes[k] === v);
        });
      });
    }
    all() { return this.children.flatMap(n => [n, ...n.all()]); }
    querySelectorAll(selector) { return this.all().filter(n => n.matches(selector)); }
    querySelector(selector) { return this.all().find(n => n.matches(selector)) ?? null; }
    closest(selector) {
      for (let n = this; n; n = n.parentElement) if (n.matches?.(selector)) return n;
      return null;
    }
    focus() { doc.activeElement = this; }
    showModal() { this.open = true; this.attributes.open = ''; }
    close() { this.open = false; delete this.attributes.open; }
  }
  const doc = { createElement: tag => new El(tag), activeElement: null };
  doc.body = new El('body');
  const root = new El('div');
  doc.body.append(root);
  return { doc, root };
}

const escapeHtml = value => String(value).replaceAll('&', '&amp;').replaceAll('<', '&lt;')
  .replaceAll('>', '&gt;').replaceAll('"', '&quot;');
for (const locale of ['zh-Hant', 'en']) {
  setCurrentLocale(locale);
  for (const [code, error, field] of [
    [MISINFO, 'invalid_source_url', 'sourceUrl'],
    [MISINFO, 'invalid_signals', 'signals'],
    [AUTOMATED, 'invalid_signals', 'signals'],
  ]) {
    const { doc, root } = dom();
    const signal = REPORT_SIGNALS[code][0];
    let reject = true;
    const requests = [];
    const b = backend('new', { body: { error }, status: 422 });
    const success = backend();
    const fetchImpl = async (url, options) => {
      const body = JSON.parse(options.body);
      if (body.reason_code !== REPORT_DETAILS_PROBE) requests.push(body);
      return (reject ? b : success).fetchImpl(url, options);
    };
    const session = { authenticated: true, subjectDid: 'did:elix:reporter' };
    const windowLike = { location: { hash: '#/' }, addEventListener() {}, removeEventListener() {}, matchMedia: () => ({ matches: true, addEventListener() {}, removeEventListener() {} }) };
    const dialogApi = createReportDialog({
      root, windowLike, getSession: () => session,
      submit: async request => createReportClient({ fetchImpl })(request, session),
    });
    dialogApi.open(thread);
    const dialog = doc.body.querySelector('.report-dialog');
    const content = dialog.children[0];
    dialog.dispatch('click', { target: content.querySelector('[data-report-category][value="' + code + '"]') });
    const chip = content.querySelector('[data-report-signal="' + signal + '"]');
    chip.checked = true;
    dialog.dispatch('change', { target: chip });
    const note = '保留 <內容> & details';
    const noteEl = content.querySelector('[data-report-input="note"]');
    noteEl.value = note;
    dialog.dispatch('input', { target: noteEl });
    const source = 'https://example.org/a?x=1&y=2';
    if (code === MISINFO) {
      const el = content.querySelector('[data-report-input="sourceUrl"]');
      el.value = source;
      dialog.dispatch('input', { target: el });
    }
    dialog.dispatch('submit');
    await new Promise(resolve => setImmediate(resolve));
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(requests.length, 1);
    const expected = t(field === 'sourceUrl' ? 'report.u3.misinfo.url.error' : 'report.u3.error.signals');
    assert.notEqual(expected, 'report.u3.error.signals');
    assert.ok(content.innerHTML.includes('data-report-error="' + field + '" role="alert">' + escapeHtml(expected) + '</span>'), content.innerHTML);
    assert.ok(content.innerHTML.includes(escapeHtml(note)));
    assert.match(content.innerHTML, new RegExp('data-report-signal="' + signal + '"[^>]* checked'));
    if (code === MISINFO) assert.ok(content.innerHTML.includes(escapeHtml(source)));
    assert.match(content.innerHTML, /aria-invalid="true"/);

    reject = false;
    dialog.dispatch('submit');
    await new Promise(resolve => setImmediate(resolve));
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(requests.length, 2);
    assert.equal(requests[1].note, note);
    assert.deepEqual(requests[1].signals, [signal]);
    dialogApi.destroy();
  }
}
setCurrentLocale('zh-Hant');
console.log('ok - structured report details and legacy compatibility');
