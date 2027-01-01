import assert from 'node:assert/strict';
import { createForumDataAdapter } from '../src/forum_data_adapter.mjs';
import { renderPageBody } from '../src/forum_page_renderers.mjs';
import { createPageController, parseRoute, routeToHash } from '../src/page_routes.mjs';
import { groupReportsByBoard, normalizeReport } from '../src/moderation_model.mjs';
import { setCurrentLocale } from '../src/web_i18n.mjs';

const originalTZ = process.env.TZ;
const originalNow = Date.now;
const now = Date.parse('2027-01-01T12:00:00Z');
const hour = 3600000;
const iso = (hours) => new Date(now + hours * hour).toISOString();
Date.now = () => now;
process.env.TZ = 'Asia/Taipei';

const admin = { authenticated: true, subjectDid: 'did:elix:admin', authRail: 'v3_hosted', canReviewSafety: true };
const moderator = { ...admin, subjectDid: 'did:elix:moderator', canReviewSafety: false };
const platform = (id, extra = {}) => ({
  id, reviewer: 'platform', status: 'open', reason_code: 'spam',
  target_ref: 'thread:t-' + id, inserted_at: iso(-100), ...extra,
});
const board = (id, extra = {}) => ({
  id, reviewer: 'board', board_id: 'general', status: 'open', target_kind: 'thread',
  target_ref: 't-' + id, reason_code: 'spam', inserted_at: iso(-100), ...extra,
});

let legacy = false;
let fail = false;
let calls = [];
let session = admin;
const late = platform(7, { due_at: '2026-12-31T18:30:00.000000Z', overdue: true });
const soon = platform(8, { due_at: iso(74), overdue: false });
const oneDay = platform(9, { due_at: iso(25), overdue: false });
const hours = platform(10, { due_at: iso(3), overdue: false });

const adapter = createForumDataAdapter({
  relayBaseUrl: '', storage: null,
  fetchImpl: async (input) => {
    const raw = String(input);
    calls.push(raw);
    const url = new URL(raw, 'http://localhost');
    let body;
    if (url.pathname === '/api/v3/safety/cases') {
      if (fail) return new Response(JSON.stringify({ error: 'unavailable' }), {
        status: 503, headers: { 'content-type': 'application/json' },
      });
      const history = url.searchParams.get('view') === 'history';
      let cases = history
        ? [platform(7, { status: 'dismissed', due_at: iso(-10), overdue: false,
            decision_reason: 'done' }),
           platform(11, { status: 'actioned', due_at: iso(20), overdue: false })]
        : [late, soon, oneDay, hours];
      if (!legacy && url.searchParams.has('overdue')) {
        const value = url.searchParams.get('overdue') === 'true';
        cases = cases.filter((row) => row.overdue === value);
      }
      if (legacy) cases = cases.map(({ due_at, overdue, ...rest }) => rest);
      body = {
        account_did: session.subjectDid, open: 4, history, cases,
        next: url.searchParams.has('after') ? null : 12,
        ...(legacy ? {} : { overdue: 6 }),
      };
    } else if (url.pathname === '/api/v1/forum-host/web/moderation/reports') {
      body = { reports: legacy
        ? [board(7), board(8)]
        : [board(7, { due_at: iso(50), overdue: false }),
           board(8, { due_at: iso(-5), overdue: true }),
           board(9, { status: 'resolved', due_at: iso(-5), overdue: true })] };
    } else if (url.pathname === '/api/v1/forum-host/web/moderation/actions') {
      body = { actions: [] };
    } else {
      throw new Error('Unexpected request: ' + raw);
    }
    return new Response(JSON.stringify(body), { status: 200, headers: { 'content-type': 'application/json' } });
  },
});

let hash = '#/moderation';
const controller = createPageController({
  getCurrentHash: () => hash,
  sessionLifecycle: { async restore() { return { status: 'authenticated', viewModel: session }; } },
  forumDataAdapter: adapter,
});

async function load(next = hash) {
  hash = next;
  calls = [];
  const state = await controller.loadCurrentRoute();
  return renderPageBody(state.viewModel);
}
const safetyCalls = () => calls.filter((url) => url.includes('/api/v3/safety/cases'));
const query = () => {
  assert.equal(safetyCalls().length, 1);
  return Object.fromEntries(new URL(safetyCalls()[0], 'http://localhost').searchParams);
};
function item(html, key) {
  const start = html.indexOf('data-case-key="' + key + '"');
  assert.notEqual(start, -1, key);
  const end = html.indexOf(key.startsWith('platform:') ? '</details>' : '</article>', start);
  return html.slice(start, end);
}
const decode = (value) => value.replaceAll('&amp;', '&');
function link(html, label) {
  const match = [...html.matchAll(/<a\b[^>]*href="([^"]+)"[^>]*>([\s\S]*?)<\/a>/g)]
    .find((m) => m[2] === label);
  assert.ok(match, label);
  return decode(match[1]);
}
const newUi = /review-deadline|review-overdue|已逾期|只看逾期|逾期未結案|Review deadline|Overdue/;

try {
  for (const locale of ['zh-Hant', 'en']) {
    setCurrentLocale(locale);
    const en = locale === 'en';

    // Current production Backend: no deadline fields.
    legacy = true;
    const old = await load('#/moderation');
    assert.doesNotMatch(old, newUi);
    assert.deepEqual(query(), {});
    assert.match(item(old, 'platform:7'), /<\/summary>/);
    assert.equal(await load('#/moderation?overdue=true'), old);
    legacy = false;
    assert.doesNotMatch(await loadWithOldHistory(), newUi);

    // Current Backend fields.
    const html = await load('#/moderation');
    assert.deepEqual(query(), {});
    assert.equal(calls.length, 3);
    assert.ok(html.includes(en ? 'Overdue open cases: 6' : '逾期未結案案件：6'));
    assert.match(html, en ? /role="group" aria-label="Review deadlines"/ : /role="group" aria-label="審查期限"/);
    const summary = item(html, 'platform:7').split('</summary>')[0];
    assert.match(summary, en ? /<strong class="review-overdue">.*Overdue<\/strong>/ : /<strong class="review-overdue">.*已逾期<\/strong>/);
    assert.ok(summary.includes('<time class="thread-time" datetime="2026-12-31T18:30:00.000Z">2027-01-01 02:30</time>'));
    assert.doesNotMatch(item(html, 'platform:8'), /review-overdue/);
    assert.ok(item(html, 'platform:8').includes(en ? 'Due in 3 days' : '3 天後到期'));
    assert.ok(item(html, 'platform:9').includes(en ? 'Due in 1 day' : '1 天後到期'));
    assert.ok(item(html, 'platform:10').includes(en ? 'Due within 24 hours' : '將於 24 小時內到期'));

    // Equal numeric ids in different reviewer queues remain independent.
    assert.doesNotMatch(item(html, 'board:7'), /review-overdue/);
    assert.ok(item(html, 'board:7').includes(en ? 'Due in 2 days' : '2 天後到期'));
    assert.match(item(html, 'board:8'), /review-overdue/);
    assert.doesNotMatch(item(html, 'board:9'), /review-deadline/);

    // Filter uses one server request and survives refresh, decisions' reload and pagination.
    const filterHash = link(html, en ? 'Overdue only' : '只看逾期');
    assert.equal(filterHash, '#/moderation?overdue=true');
    const filtered = await load(filterHash);
    assert.deepEqual(query(), { overdue: 'true' });
    assert.equal(calls.length, 3);
    assert.match(filtered, /data-case-key="platform:7"/);
    assert.doesNotMatch(filtered, /data-case-key="platform:8"/);
    assert.ok(filtered.includes(en ? 'Showing overdue cases only' : '目前只顯示逾期案件'));
    renderPageBody(controller.getState().viewModel);
    assert.equal(calls.length, 3);
    await load();
    assert.deepEqual(query(), { overdue: 'true' });
    assert.equal(safetyCalls().length, 1);
    const next = link(filtered, en ? 'Next page' : '下一頁');
    assert.equal(next, '#/moderation?view=open&after=12&overdue=true');
    await load(next);
    assert.deepEqual(query(), { after: '12', overdue: 'true' });

    const history = await load(link(filtered, en ? 'History' : '處理紀錄'));
    assert.deepEqual(query(), { view: 'history' });
    assert.doesNotMatch(item(history, 'platform:7'), /review-deadline/);
    assert.doesNotMatch(item(history, 'platform:11'), /review-deadline/);
    assert.doesNotMatch(history, /overdue=true/);
    assert.ok(history.includes(en ? 'Overdue open cases: 6' : '逾期未結案案件：6'));
    assert.equal(link(history, en ? 'Next page' : '下一頁'), '#/moderation?view=history&after=12');

    await load(link(filtered, en ? 'Show all cases' : '顯示全部案件'));
    assert.deepEqual(query(), {});
  }

  setCurrentLocale('en');
  function render(cases, { history = false, overdue = 0, route = '#/moderation', reports = [], viewer = admin } = {}) {
    return renderPageBody({
      page: { id: 'moderation' },
      route: parseRoute(route),
      session: viewer,
      moderation: {
        status: 'moderator', auditActions: [],
        reportGroups: groupReportsByBoard(reports.map(normalizeReport)),
        safety: { open: cases.length, history, cases, ...(overdue === undefined ? {} : { overdue }) },
      },
    });
  }

  // The server boolean wins even when the local clock disagrees.
  const mismatch = render([
    platform(1, { due_at: iso(48), overdue: true }),
    platform(2, { due_at: iso(-48), overdue: false }),
    platform(3, { due_at: iso(-48) }),
    platform(4, { due_at: '<script>alert(1)<\/script>', overdue: true }),
    platform(5, { due_at: null, overdue: false }),
    platform(6, { due_at: { bad: true }, overdue: 'true' }),
    platform(7, { status: 'dismissed', due_at: iso(-2), overdue: true }),
  ]);
  assert.match(item(mismatch, 'platform:1'), /review-overdue/);
  assert.doesNotMatch(item(mismatch, 'platform:1'), /Due in/);
  assert.match(item(mismatch, 'platform:2'), /Review deadline:/);
  assert.doesNotMatch(item(mismatch, 'platform:2'), /review-overdue|Due in/);
  assert.doesNotMatch(item(mismatch, 'platform:3'), /review-overdue/);
  assert.match(item(mismatch, 'platform:4'), /review-overdue/);
  assert.doesNotMatch(mismatch, /<script>alert/);
  assert.doesNotMatch(item(mismatch, 'platform:5'), /review-deadline/);
  assert.doesNotMatch(item(mismatch, 'platform:6'), /review-deadline/);
  assert.doesNotMatch(item(mismatch, 'platform:7'), /review-deadline/);
  assert.match(mismatch, /Overdue open cases: 0/);

  const empty = render([], { route: '#/moderation?overdue=true' });
  assert.match(empty, /No overdue cases on this page/);
  assert.equal(link(empty, 'Show all cases'), '#/moderation');

  // Deadline is rendered in the viewer's local timezone.
  process.env.TZ = 'America/Los_Angeles';
  assert.match(render([late]), />2026-12-31 10:30<\/time>/);
  process.env.TZ = 'Asia/Taipei';

  // Older Backend responses produce identical markup to null/absent fields.
  const plain = render([platform(1)], { overdue: null, reports: [board(1)] });
  const nullable = render([platform(1, { due_at: null, overdue: null })], {
    overdue: null, reports: [board(1, { due_at: null, overdue: null })],
  });
  assert.equal(nullable, plain);
  assert.doesNotMatch(plain, newUi);
  assert.equal('dueAt' in normalizeReport(board(1)), false);
  assert.equal('overdue' in normalizeReport(board(1)), false);

  const hidden = render([late], { viewer: moderator });
  assert.doesNotMatch(hidden, /safety-queue|Overdue open cases/);

  async function adapterLoad(filters, viewer = admin) {
    session = viewer;
    calls = [];
    return adapter.loadModerationConsole({ sessionViewModel: viewer, filters });
  }
  await adapterLoad({ overdue: false });
  assert.deepEqual(query(), { overdue: 'false' });
  await adapterLoad({ overdue: true, after: '5' });
  assert.deepEqual(query(), { after: '5', overdue: 'true' });
  await adapterLoad({ overdue: 'invalid' });
  assert.deepEqual(query(), {});
  await adapterLoad({ overdue: true }, moderator);
  assert.deepEqual(safetyCalls(), []);
  session = admin;

  assert.deepEqual(parseRoute('#/moderation?overdue=invalid').params, {});
  assert.deepEqual(parseRoute('#/moderation?view=history&overdue=true').params, { view: 'history' });
  assert.equal(routeToHash(parseRoute('#/moderation?overdue=true&after=3')), '#/moderation?overdue=true&after=3');

  // A failed filtered request stays an error and does not retry automatically.
  fail = true;
  hash = '#/moderation?overdue=true';
  calls = [];
  await assert.rejects(controller.loadCurrentRoute());
  assert.equal(safetyCalls().length, 1);
  fail = false;
  assert.match(await load(), /review-overdue/);
  assert.deepEqual(query(), { overdue: 'true' });
} finally {
  Date.now = originalNow;
  if (originalTZ === undefined) delete process.env.TZ;
  else process.env.TZ = originalTZ;
  setCurrentLocale('zh-Hant');
}

async function loadWithOldHistory() {
  legacy = true;
  try {
    return await load('#/moderation?view=history');
  } finally {
    legacy = false;
  }
}

console.log('ok - moderation overdue cases');

