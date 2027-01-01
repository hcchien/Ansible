// W6 · deliberation two-sample comparison, built on the shared B7 parser
// (src/deliberation_reports.mjs, from web/w1b-og-png ecbe76d0, used verbatim).
// Pure rendering helpers: no fetching. Used by SSR (consensus_view) and the browser client.
import { parseDeliberationReports, deliberationCohortLabel } from './deliberation_reports.mjs';

export const esc = (x) =>
  String(x ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);

export function displayTime(value) {
  if (value == null || value === '') return '';
  const date = new Date(typeof value === 'number' ? value * 1000 : value);
  if (!Number.isFinite(date.getTime())) return '';
  const taipei = new Date(date.getTime() + 8 * 60 * 60 * 1000);
  return taipei.toISOString().slice(0, 16).replaceAll('-', '/').replace('T', ' ') + '（台北時間）';
}

const topicPath = (t) => t.board === 'elix:public'
  ? '/deliberations/' + encodeURIComponent(t.id)
  : '/boards/' + encodeURIComponent(t.board) + '/deliberations/' + encodeURIComponent(t.id);
const listPath = (t) => t.board === 'elix:public' ? '/deliberations' : '/boards/' + encodeURIComponent(t.board) + '/deliberations';

export const ORDER = ['verified_human', 'all_accounts'];
const PUBLIC = ['cross_group_agree', 'cross_group_disagree', 'polarized', 'overall_split', 'other'];

const COPY = {
  zh: {
    compare: '並列比較', choose: '選擇要查看的結果', current: '目前的回應',
    notPublic: '尚未公開比例', progress: '回應進度', topicProgress: '話題進度',
    insufficient: '樣本不足', verifiedShort: '已驗證參與者樣本不足', allShort: '全體意見樣本不足',
    readViewpoints: '先讀觀點', viewpoints: '各方觀點', newestFirst: '依時間排序，新的在前',
    readOnly: '閱讀觀點不會送出回答。', backToResults: '返回結果',
    noViewpoints: '目前沒有可閱讀的觀點', backToList: '返回話題列表',
    privacyNote: '🔒 達標前只顯示回應人數，不顯示同意或不同意的比例。',
    itemHidden: '🔒 這項暫時不公開比例', closedItem: '結案時未公開比例',
    interim: '階段結果', final: '結案結果', asOf: '統計時間', every15: '每 15 分鐘更新',
    pendingChanges: '未含最後一批變動', accounts: '個帳號', agree: '✓ 同意', disagree: '× 不同意',
    differ: '≠ 兩組樣本結果不同　同意率相差至少 15 個百分點',
    differCount: (k) => '≠ ' + k + ' 項觀點：兩組樣本結果不同', view: '查看',
    groupedByAll: '依全體意見分類',
    common: '共同認同', commonDisagree: '共同反對', divided: '看法最不同',
    polarized: '兩邊看法不同', overall_split: '整體接近各半', other: '其他觀點', moreNeeded: '仍需更多回應',
    emptySection: '目前沒有符合條件的項目', byTime: '按時間查看全部觀點',
    viewAll: (n) => '查看全部 ' + n + ' 項',
    viewAllOpinions: '看全體意見', viewVerified: '看已驗證參與者',
    closedNoStats: '這場審議未公開統計結果', noResults: '還沒有可公開的結果',
    method: '計算方式',
    overlap: '已驗證參與者已包含在全體意見中，兩組人數不能相加。每個帳號每句只算一次，不加權。',
    notBetter: '驗證只代表參與來源另外經過確認，不代表這組意見較正確或較具代表性。',
    lv2Only: '這份報告的已驗證參與者只包含作答和統計時都具有效 Lv.2 的帳號。這不代表這些意見較正確。',
    lv2OrWitness: '這裡的「已驗證」指作答和統計時都有效的 Lv.2 證件驗證，或兩個時間點都有效、且本人同意納入統計的社群見證。',
    formula: '同意率＝同意 ÷（同意＋不同意）。跳過不計入。',
    progressHelp: (t) => '回應進度：統計這場話題中，至少回應過一個觀點的人數，包含跳過；同一人只算一次。每句觀點也需要至少 ' + t + ' 個同意或不同意的回答，才會顯示該句比例。',
    version: '方法版本',
    limitation: '結果來自主動參與這場討論的帳號。驗證可減少重複參與，無法排除集體動員。結果不代表全體民意。',
    mine: '我的回應', choices: ['同意', '不同意', '跳過'], original: '原討論串', discussion: '討論',
    responded: (n, t) => '已有 ' + n + ' 人回應，' + t + ' 人後顯示比例',
    respondedNoPublic: (n) => '已有 ' + n + ' 人回應，目前尚未公開比例',
    closedResponded: (n) => '結案時有 ' + n + ' 人回應，未公開比例',
    progressAria: (s, n, t) => s + '回應進度，已有 ' + n + ' 人回應，至少需要 ' + t + ' 人',
    thresholdOnly: (t) => '樣本不足・門檻 ' + t,
    statuses: {
      under_review: '短時間參與增加，結果複核中',
      recomputing: '資料變動，重新統計中',
      unavailable: '統計暫不可用',
    },
    unknownStatus: '統計暫不可用',
    cannotShow: '暫時無法顯示',
  },
  en: {
    compare: 'Compare both', choose: 'Choose which results to view', current: 'Current responses',
    notPublic: 'Results not yet public', progress: 'Response progress', topicProgress: 'Topic progress',
    insufficient: 'Not enough responses', verifiedShort: 'Not enough verified participants',
    allShort: 'Not enough responses in all opinions',
    readViewpoints: 'Read viewpoints', viewpoints: 'Viewpoints', newestFirst: 'Newest first',
    readOnly: 'Reading viewpoints does not submit a response.', backToResults: 'Back to results',
    noViewpoints: 'There are no viewpoints to read', backToList: 'Back to deliberations',
    privacyNote: '🔒 Until the threshold is met, only response counts are shown, not agreement or disagreement percentages.',
    itemHidden: '🔒 Percentages for this viewpoint are not public', closedItem: 'Percentages not published when closed',
    interim: 'Interim results', final: 'Final results', asOf: 'Statistics as of', every15: 'Updated every 15 minutes',
    pendingChanges: 'Latest changes not included', accounts: 'accounts', agree: '✓ Agree', disagree: '× Disagree',
    differ: '≠ The two samples differ. Agreement differs by at least 15 percentage points.',
    differCount: (k) => '≠ ' + k + ' viewpoints: the two samples differ', view: 'View',
    groupedByAll: 'Grouped by all opinions',
    common: 'Common ground', commonDisagree: 'Common disagreement', divided: 'Most divided',
    polarized: 'Two sides differ', overall_split: 'Overall, close to an even split', other: 'Other viewpoints',
    moreNeeded: 'More responses needed',
    emptySection: 'No viewpoints currently match', byTime: 'View all viewpoints by time',
    viewAll: (n) => 'View all (' + n + ')',
    viewAllOpinions: 'View all opinions', viewVerified: 'View verified participants',
    closedNoStats: 'No statistics were published for this deliberation', noResults: 'No public results yet',
    method: 'How results are calculated',
    overlap: 'Verified participants are included in all opinions; do not add the two counts together. Each account counts once per viewpoint, with no weighting.',
    notBetter: 'Verification only means the participant source was additionally checked. It does not mean these opinions are more correct or more representative.',
    lv2Only: 'In this report, verified participants include only accounts with Lv.2 valid both when answering and when counting. This does not mean these opinions are more correct.',
    lv2OrWitness: 'Here, “verified” means Lv.2 ID verification valid both when answering and when counting, or community vouching valid at both times with the participant\'s consent to be included.',
    formula: 'Agreement = agree ÷ (agree + disagree). Skips are excluded.',
    progressHelp: (t) => 'Response progress counts people who responded to at least one viewpoint in this deliberation, including skips. Each person counts once. Each viewpoint also needs at least ' + t + ' agree or disagree responses before its percentages appear.',
    version: 'Method version',
    limitation: 'Results come from accounts that chose to join this discussion. Verification can reduce duplicate participation but cannot rule out coordinated mobilization. Results do not represent public opinion.',
    mine: 'My response', choices: ['Agree', 'Disagree', 'Skip'], original: 'Original thread', discussion: 'Discussion',
    responded: (n, t) => n + ' people have responded. Percentages appear after ' + t,
    respondedNoPublic: (n) => n + ' people have responded. Percentages are not public yet',
    closedResponded: (n) => n + ' people had responded when this closed. Percentages were not published',
    progressAria: (s, n, t) => s + ' response progress: ' + n + ' people have responded; at least ' + t + ' needed',
    thresholdOnly: (t) => 'Not enough responses · threshold ' + t,
    statuses: {
      under_review: 'Participation rose quickly; results are under review',
      recomputing: 'Data changed; recalculating',
      unavailable: 'Statistics temporarily unavailable',
    },
    unknownStatus: 'Statistics temporarily unavailable',
    cannotShow: 'Temporarily unavailable',
  },
};
export const isEnglish = (locale) => /^en(?:-|$)/i.test(String(locale ?? ''));
export const copyFor = (locale) => (isEnglish(locale) ? COPY.en : COPY.zh);
export const cohortLabel = (cohort, locale) => deliberationCohortLabel(cohort, isEnglish(locale) ? 'en' : 'zh-TW');

// Dual comparison only when the B7 field is present. Prod backend (no reports) keeps current behavior.
export function hasReports(t) {
  return Boolean(t && typeof t === 'object' && t.reports !== undefined && t.reports !== null);
}

export function compareMode(value) {
  return value === 'all_accounts' || value === 'verified_human' ? value : 'compare';
}

export function views(t) {
  const v = parseDeliberationReports(t);
  if (!v.legacy) {
    for (const c of ORDER) {
      const raw = t.reports?.[c];
      if (!raw || typeof raw !== 'object') continue;
      if (v[c].status === 'below_threshold' && v[c].sourceStatus === 'below_threshold' &&
          raw.as_of != null && raw.as_of !== '') {
        v[c] = { ...v[c], asOf: raw.as_of };
      }
      // Older B7 responses use insufficient before the first snapshot.
      // Never invent a count or borrow the other cohort's threshold.
      const privacy = v[c].reasonCodes.some((x) => /privacy|suppress/.test(x)) ||
        raw.suppressed || raw.privacy_suppressed || raw.public === false;
      if (v[c].sourceStatus === 'insufficient' && (raw.cohort == null || raw.cohort === c) && !privacy) {
        const th = Number.isSafeInteger(raw.threshold) && raw.threshold > 0 ? raw.threshold : null;
        v[c] = { ...v[c], status: 'below_threshold', participantCount: null, threshold: th, items: [],
          asOf: raw.as_of ?? null };
      }
    }
  }
  return v;
}

const BLOCKED = ['under_review', 'recomputing'];
// Review / recomputation on either cohort (or the legacy report) pauses the whole comparison.
export function blockedStatus(t, v = views(t)) {
  const legacy = t?.report?.status;
  if (BLOCKED.includes(legacy)) return legacy;
  for (const c of ORDER) if (BLOCKED.includes(v[c].sourceStatus)) return v[c].sourceStatus;
  return null;
}

export function itemDisplayable(item) {
  if (!item || typeof item !== 'object') return false;
  if ((item.reason_codes ?? []).includes('privacy_suppressed')) return false;
  if (!PUBLIC.includes(item.classification)) return false;
  const ok = (x) => typeof x === 'number' && Number.isFinite(x) && x >= 0 && x <= 1;
  return ok(item.agree_ratio) && ok(item.disagree_ratio);
}
export function itemFor(view, sid) {
  if (view.status !== 'ready') return null;
  return view.items.find((i) => i && i.statement_id === sid) ?? null;
}
export const pct = (ratio) => Math.round(ratio * 100);
export function cohortHasResults(view) {
  return view.status === 'ready' && view.items.some(itemDisplayable);
}
// Revised U2: a cohort whose threshold is missing or not a positive integer shows 暫時無法顯示.
export function unavailableText(view, c) {
  if (view.threshold == null && !['under_review', 'recomputing', 'unavailable'].includes(view.sourceStatus)) return c.cannotShow;
  return c.statuses[view.sourceStatus] ?? c.unknownStatus;
}
const closed = (t) => Boolean(t?.status) && t.status !== 'collecting';

// Progress for a cohort without public results. Never turns a missing count into 0.
export function progressInfo(view, cohort, t, locale) {
  const c = copyFor(locale);
  const name = cohortLabel(cohort, locale);
  const n = view.participantCount, th = view.threshold;
  if (view.status === 'unavailable') {
    const s = unavailableText(view, c);
    return { text: s, value: null, fraction: null, aria: name + ' ' + s, state: 'unavailable' };
  }
  if (n == null) {
    const text = th != null ? c.thresholdOnly(th) : c.insufficient;
    return { text, value: null, fraction: null, aria: name + ' ' + text, state: 'missing' };
  }
  if (th == null) {
    const text = c.respondedNoPublic(n);
    return { text, value: null, fraction: null, aria: name + ' ' + text, state: 'missing' };
  }
  const value = Math.min(n, th) + '/' + th;
  const fraction = Math.min(n / th, 1);
  let text;
  if (closed(t)) text = c.closedResponded(n);
  else if (n >= th) text = c.respondedNoPublic(n);
  else text = c.responded(n, th);
  const aria = n < th && !closed(t) ? c.progressAria(name, n, th) : name + ' ' + text;
  return { text, value, fraction, aria, state: 'progress' };
}

function bar(p) {
  if (p.fraction == null) return '';
  return '<progress class="response-progress" max="1000" value="' + Math.round(p.fraction * 1000) + '" aria-label="' + esc(p.aria) + '"></progress>';
}

function readLink(t, locale, primary) {
  const c = copyFor(locale);
  if (!(t.statements ?? []).some((s) => s.kind === 'ordinary')) {
    return '<p>' + esc(c.noViewpoints) + '</p><a href="' + esc(listPath(t)) + '">' + esc(c.backToList) + '</a>';
  }
  return '<a class="button' + (primary ? '' : ' light') + '" data-viewpoints href="#viewpoints">' + esc(c.readViewpoints) + '</a>';
}

export function modeSwitch(t, mode, locale) {
  const c = copyFor(locale);
  const path = topicPath(t);
  const opt = (value, label, href) =>
    '<a data-compare-mode="' + value + '" aria-current="' + (mode === value) + '" href="' + esc(href) + '">' +
    (mode === value ? '✓ ' : '') + esc(label) + '</a>';
  return '<nav class="segments compare-switch" aria-label="' + esc(c.choose) + '">' +
    opt('compare', c.compare, path + '#results') +
    opt('verified_human', cohortLabel('verified_human', locale), path + '?cohort=verified_human#results') +
    opt('all_accounts', cohortLabel('all_accounts', locale), path + '?cohort=all_accounts#results') + '</nav>';
}

function marker(cohort) { return cohort === 'verified_human' ? '●' : '■'; }

function cohortHeader(view, cohort, t, locale) {
  const c = copyFor(locale);
  const name = cohortLabel(cohort, locale);
  const head = '<p class="cohort-status" data-cohort="' + cohort + '">';
  if (cohortHasResults(view)) {
    return head + marker(cohort) + ' ' + esc(name) + ' · ' + esc(closed(t) ? c.final : c.interim) +
      (view.participantCount != null ? ' · ' + esc(view.participantCount) + ' ' + esc(c.accounts) : '') + '</p>';
  }
  if (view.status === 'unavailable') {
    const s = unavailableText(view, c);
    return head + esc(name) + ' · ' + esc(s) + '</p>';
  }
  const p = progressInfo(view, cohort, t, locale);
  const short = view.status === 'below_threshold' && view.participantCount != null
    ? esc(cohort === 'verified_human' ? c.verifiedShort : c.allShort) + ' · ' : '';
  return head + short + esc(name) + ' · ' + esc(c.notPublic) + '</p>' +
    '<div class="cohort-progress" data-cohort="' + cohort + '">' +
    (p.value ? '<span class="progress-value">' + esc(name) + ' ' + esc(p.value) + '</span> ' : '') +
    '<small>' + esc(c.progress) + ' · ' + esc(p.text) + '</small> ' + bar(p) + '</div>';
}

function snapshotTime(v) {
  for (const c of ORDER) if (v[c].asOf) return v[c].asOf;
  return null;
}

export function compareSummary(t, mode = 'compare', locale = 'zh') {
  const c = copyFor(locale);
  const v = views(t);
  const sw = modeSwitch(t, mode, locale);
  const open = '<section class="snapshot compare" id="outcome" aria-label="' + esc(c.current) + '"><h2>' + esc(c.current) + '</h2>' + sw;
  const blocked = blockedStatus(t, v);
  if (blocked) {
    return open + '<p role="status">' + esc(c.statuses[blocked]) + '</p><p>' + readLink(t, locale, false) + '</p></section>';
  }
  const shown = mode === 'compare' ? ORDER : [mode];
  const headers = shown.map((k) => cohortHeader(v[k], k, t, locale)).join('');
  const time = snapshotTime(v);
  const pending = ORDER.some((k) => (v[k].reasonCodes ?? []).includes('pending_changes'));
  const lacking = shown.some((k) => !cohortHasResults(v[k]));
  let jump = '';
  if (mode !== 'compare' && !cohortHasResults(v[mode])) {
    const other = mode === 'verified_human' ? 'all_accounts' : 'verified_human';
    if (cohortHasResults(v[other])) {
      jump = ' <a data-compare-mode="compare" href="' + esc(topicPath(t)) + '#results">' +
        esc(mode === 'verified_human' ? c.viewAllOpinions : c.viewVerified) + '</a>';
    }
  }
  return open + headers +
    '<small>' + (time ? esc(c.asOf) + ' ' + esc(displayTime(time)) + ' · ' : '') + esc(c.every15) +
    (pending ? ' · ' + esc(c.pendingChanges) : '') + '</small>' +
    (lacking ? '<p class="waiting">' + esc(c.privacyNote) + '</p><p>' + readLink(t, locale, false) + jump + '</p>' : '') +
    '</section>';
}

export function compareTopicInfo(t, locale = 'zh') {
  const c = copyFor(locale);
  const v = views(t);
  const blocked = blockedStatus(t, v);
  if (blocked) return '<div class="sample-status"><p role="status">' + esc(c.statuses[blocked]) + '</p></div>';
  return '<div class="sample-status">' + ORDER.map((k) => cohortHeader(v[k], k, t, locale)).join('') + '</div>';
}

export function differs(v, sid) {
  const a = itemFor(v.verified_human, sid), b = itemFor(v.all_accounts, sid);
  if (!itemDisplayable(a) || !itemDisplayable(b)) return false;
  return a.different === true || b.different === true;
}

function sectionOf(cls) {
  if (cls === 'cross_group_agree' || cls === 'cross_group_disagree') return 'common';
  if (cls === 'polarized' || cls === 'overall_split') return 'divided';
  if (cls === 'other') return 'other';
  return 'more';
}
const classLabel = (cls, c) => ({
  cross_group_agree: c.common, cross_group_disagree: c.commonDisagree, polarized: c.polarized,
  overall_split: c.overall_split, other: c.other,
}[cls] ?? c.moreNeeded);

function ratioRow(item, cohort, locale, note) {
  const c = copyFor(locale);
  const a = pct(item.agree_ratio), d = pct(item.disagree_ratio);
  return '<div class="compare-row" data-cohort="' + cohort + '"><span class="cohort-name">' + marker(cohort) + ' ' +
    esc(cohortLabel(cohort, locale)) + '</span> ' +
    '<progress class="opinion-bar compare-bar" aria-hidden="true" value="' + a + '" max="100"></progress> ' +
    '<span class="opinion-key"><span>' + esc(c.agree) + ' ' + a + '%</span> <span>' + esc(c.disagree) + ' ' + d + '%</span></span>' +
    (note ? ' <small>' + esc(note) + '</small>' : '') + '</div>';
}

function hiddenRow(view, cohort, t, locale) {
  const c = copyFor(locale);
  const name = '<span class="cohort-name">' + marker(cohort) + ' ' + esc(cohortLabel(cohort, locale)) + '</span> ';
  if (view.status === 'below_threshold' || (view.status === 'unavailable' && view.sourceStatus === 'insufficient')) {
    const p = progressInfo(view, cohort, t, locale);
    return '<div class="compare-row" data-cohort="' + cohort + '">' + name + '<small>' + esc(c.topicProgress) + ' ' +
      (p.value ? esc(p.value) + ' · ' : '') + esc(p.text) + '</small></div>';
  }
  if (view.status === 'unavailable' && view.sourceStatus !== 'ready') {
    const s = unavailableText(view, c);
    return '<div class="compare-row" data-cohort="' + cohort + '">' + name + '<small>' + esc(s) + '</small></div>';
  }
  return '<div class="compare-row" data-cohort="' + cohort + '">' + name + '<small>' +
    esc(closed(t) ? c.closedItem : c.itemHidden) + '</small></div>';
}

function methodDetails(t, v, locale) {
  const c = copyFor(locale);
  const version = ORDER.map((k) => v[k].algorithmVersion).find(Boolean) ?? t?.report?.algorithm_version;
  const threshold = ORDER.map((k) => v[k].threshold).find((x) => x != null);
  return '<details class="calc-method"><summary>' + esc(c.method) + '</summary><p>' + esc(c.overlap) + '</p><p>' +
    esc(version === '1.0' ? c.lv2Only : c.lv2OrWitness) + '</p><p>' + esc(c.notBetter) + '</p><p>' + esc(c.formula) + '</p>' +
    (threshold != null ? '<p>' + esc(c.progressHelp(threshold)) + '</p>' : '') +
    '<p>' + esc(c.every15) + (version ? ' · ' + esc(c.version) + ' v' + esc(version) : '') + '</p></details>';
}

export function compareResults(t, mine = {}, mode = 'compare', locale = 'zh') {
  const c = copyFor(locale);
  const v = views(t);
  const blocked = blockedStatus(t, v);
  if (blocked) {
    return '<section class="compare-blocked"><p role="status">' + esc(c.statuses[blocked]) + '</p><p>' + readLink(t, locale, false) + '</p></section>';
  }
  const shown = mode === 'compare' ? ORDER : [mode];
  const rows = (t.statements ?? []).filter((s) => s.kind === 'ordinary').map((s) => {
    const items = Object.fromEntries(ORDER.map((k) => [k, itemFor(v[k], s.id)]));
    const ok = Object.fromEntries(ORDER.map((k) => [k, itemDisplayable(items[k])]));
    let basis = null;
    if (mode === 'compare') basis = ok.verified_human ? 'verified_human' : ok.all_accounts ? 'all_accounts' : null;
    else basis = ok[mode] ? mode : null;
    return { s, items, ok, basis, section: basis ? sectionOf(items[basis].classification) : 'more' };
  });
  const anyShown = rows.some((r) => shown.some((k) => r.ok[k]));
  if (!anyShown) {
    return '<section class="compare-empty"><p><b>' + esc(closed(t) ? c.closedNoStats : c.noResults) + '</b></p>' +
      (shown.some((k) => !cohortHasResults(v[k])) ? '' : '<p class="waiting">' + esc(c.privacyNote) + '</p>') +
      '<p>' + readLink(t, locale, true) + '</p></section>' + methodDetails(t, v, locale);
  }
  const card = ({ s, items, ok, basis }) => {
    const lines = shown.map((k) => {
      if (!ok[k]) return hiddenRow(v[k], k, t, locale);
      let note = '';
      const cls = items[k].classification;
      if (mode === 'compare' && ok.verified_human && ok.all_accounts &&
          items.verified_human.classification !== items.all_accounts.classification) note = classLabel(cls, c);
      else if (['cross_group_disagree', 'polarized', 'overall_split'].includes(cls)) note = classLabel(cls, c);
      return ratioRow(items[k], k, locale, note);
    }).join('');
    const grouped = mode === 'compare' && basis === 'all_accounts' ? '<small>' + esc(c.groupedByAll) + '</small>' : '';
    const label = basis ? classLabel(items[basis].classification, c) : c.moreNeeded;
    return '<article id="s-' + esc(s.id) + '" class="compare-card"><b>' + esc(label) + '</b> ' + grouped +
      '<h3 tabindex="-1">' + esc(s.text) + '</h3>' + lines +
      (differs(v, s.id) ? '<p class="difference-note">' + esc(c.differ) + '</p>' : '') +
      (mine[s.id] != null ? '<p>' + esc(c.mine) + ' · ' + esc(c.choices[mine[s.id]] ?? '') + '</p>' : '') +
      (s.source_thread_id ? '<a href="/#/boards/' + encodeURIComponent(t.board) + '/threads/' + encodeURIComponent(s.source_thread_id) + '">' + esc(c.original) + '</a> ' : '') +
      '<a href="#discussion">' + esc(c.discussion) + '</a></article>';
  };
  const sections = ['common', 'divided', 'other', 'more'].map((key) => {
    const list = rows.filter((r) => r.section === key);
    const title = c[key === 'more' ? 'moreNeeded' : key];
    const cls = key === 'divided' ? 'division' : key === 'common' ? 'agreement' : '';
    let body;
    if (!list.length) body = '<p><small>' + esc(c.emptySection) + '</small></p>';
    else if (key === 'common') {
      const agree = list.filter((r) => !r.basis || r.items[r.basis].classification !== 'cross_group_disagree');
      const disagree = list.filter((r) => r.basis && r.items[r.basis].classification === 'cross_group_disagree');
      body = agree.map(card).join('') + (disagree.length ? '<h3 class="subsection">' + esc(c.commonDisagree) + '</h3>' + disagree.map(card).join('') : '');
    } else if (key === 'divided') {
      const pol = list.filter((r) => r.basis && r.items[r.basis].classification === 'polarized');
      const split = list.filter((r) => !(r.basis && r.items[r.basis].classification === 'polarized'));
      body = pol.map(card).join('') + (split.length ? '<h3 class="subsection">' + esc(c.overall_split) + '</h3>' + split.map(card).join('') : '');
    } else body = list.map(card).join('');
    // Long sections collapse after three cards, as the current page does.
    if (list.length > 3 && key !== 'common' && key !== 'divided') {
      body = list.slice(0, 3).map(card).join('') + '<details><summary>' + esc(c.viewAll(list.length)) + '</summary>' + list.slice(3).map(card).join('') + '</details>';
    }
    return '<h2 class="' + cls + '">' + esc(title) + '</h2>' + body;
  }).join('');
  const diffs = rows.filter((r) => differs(v, r.s.id));
  const byTime = [...rows].sort((a, b) => (Number(b.s.created) || 0) - (Number(a.s.created) || 0));
  return (diffs.length ? '<p class="difference-summary">' + esc(c.differCount(diffs.length)) + ' <a href="#s-' + esc(diffs[0].s.id) + '">' + esc(c.view) + '</a></p>' : '') +
    sections +
    '<details class="by-time"><summary>' + esc(c.byTime) + '</summary>' + byTime.map(card).join('') + '</details>' +
    methodDetails(t, v, locale);
}

export function viewpointsPage(t, locale = 'zh') {
  const c = copyFor(locale);
  const list = (t.statements ?? []).filter((s) => s.kind === 'ordinary')
    .sort((a, b) => (Number(b.created) || 0) - (Number(a.created) || 0));
  const anchors = (t.statements ?? []).filter((s) => s.kind === 'anchor');
  const back = '<a href="#results" data-viewpoints-back>← ' + esc(c.backToResults) + '</a>';
  return '<section id="viewpoints" class="viewpoints"><p>' + back + '</p><h2 tabindex="-1">' + esc(c.viewpoints) + '</h2>' +
    '<p><small>' + esc(c.newestFirst) + '</small></p><p>' + esc(c.readOnly) + '</p>' +
    anchors.map((s) => '<p class="question">' + esc(s.text) + '</p>').join('') +
    (list.length ? list.map((s) => '<article><h3>' + esc(s.text) + '</h3>' +
      (s.source_thread_id ? '<a href="/#/boards/' + encodeURIComponent(t.board) + '/threads/' + encodeURIComponent(s.source_thread_id) + '">' + esc(c.original) + '</a> ' : '') +
      '<a href="#discussion">' + esc(c.discussion) + '</a></article>').join('') : '<p>' + esc(c.noViewpoints) + '</p>') +
    '<p>' + back + '</p></section>';
}

// Directory list card: uses reports already in the list response, never an extra request.
export function listSampleStatus(t, locale = 'zh') {
  if (!hasReports(t)) return null;
  const c = copyFor(locale);
  const v = views(t);
  const blocked = blockedStatus(t, v);
  if (blocked) return { text: c.statuses[blocked], lines: [] };
  const lines = [];
  for (const k of ORDER) {
    const view = v[k];
    if (cohortHasResults(view)) continue;
    const name = cohortLabel(k, locale);
    if (view.status === 'unavailable') { lines.push(name + ' ' + unavailableText(view, c)); continue; }
    const p = progressInfo(view, k, t, locale);
    lines.push(p.value ? name + ' ' + p.value : name + ' ' + p.text);
  }
  return { text: lines.length ? c.notPublic : null, lines };
}

// Share card / OG sample lines (revised U2 §2.11, C88–C90): the question plus each
// cohort's N/T, both before and after the threshold. Never ratios; N above T is not truncated.
export function shareSamples(t, locale = 'zh') {
  if (!hasReports(t)) return null;
  const c = copyFor(locale);
  const v = views(t);
  const blocked = blockedStatus(t, v);
  return ['all_accounts', 'verified_human'].map((k) => {
    const view = v[k];
    const label = cohortLabel(k, locale);
    if (blocked) return { cohort: k, state: 'unavailable', text: label + ' ' + c.statuses[blocked] };
    const n = view.participantCount, th = view.threshold;
    if (view.status === 'unavailable' || n == null || th == null) {
      const why = view.status === 'unavailable' && BLOCKED.includes(view.sourceStatus)
        ? unavailableText(view, c) : c.cannotShow;
      return { cohort: k, state: 'unavailable', text: label + ' ' + why };
    }
    return { cohort: k, state: n < th ? 'progress' : 'ready', text: label + ' ' + n + '/' + th };
  });
}

export function shareAlt(t, locale = 'zh') {
  const lines = shareSamples(t, locale);
  if (!lines) return null;
  const q = String(t.prompt || t.title || '');
  const c = copyFor(locale);
  return isEnglish(locale)
    ? q + ': ' + lines[0].text + ', ' + lines[1].text.charAt(0).toLowerCase() + lines[1].text.slice(1) + '. Results do not represent public opinion.'
    : q + '：' + lines[0].text + '，' + lines[1].text + '。結果不代表全體民意。';
}
