import assert from 'node:assert/strict';
import {
  deliberationCohortLabel,
  parseDeliberationReports,
} from '../src/deliberation_reports.mjs';
import { buildDeliberationCard, buildOgImageAlt, renderDynamicOgSvg } from '../src/og_image.mjs';

const ready = (cohort, count = 42, threshold = 25) => ({
  status: 'ready', cohort, participant_count: count, threshold,
  mode: 'consensus_v1', algorithm_version: '1.1', as_of: '2027-01-01T00:00:00Z',
  reason_codes: [],
  items: [
    { statement_id: 'a', classification: 'common', different: false, reason_codes: [], agree_ratio: 0.75, disagree_ratio: 0.25 },
    { statement_id: 'b', classification: null, different: null, reason_codes: ['privacy_suppressed'] },
  ],
});

const topic = {
  title: '公共討論',
  reports: {
    all_accounts: ready('all_accounts'),
    verified_human: {
      status: 'below_threshold', participant_count: 3, threshold: 14,
      // Even unexpected extra fields must not leak pre-threshold ratios.
      agree_ratio: 0.8, items: [{ agree_ratio: 0.8 }],
    },
  },
};
const parsed = parseDeliberationReports(topic);
assert.equal(parsed.legacy, false);
assert.equal(parsed.all_accounts.status, 'ready');
assert.equal(parsed.all_accounts.participantCount, 42);
assert.equal(parsed.all_accounts.threshold, 25);
assert.equal(parsed.all_accounts.items[0].agree_ratio, 0.75);
assert.equal(parsed.all_accounts.items[1].classification, null);
assert.equal(parsed.all_accounts.items[1].agree_ratio, undefined);
assert.equal(parsed.verified_human.status, 'below_threshold');
assert.equal(parsed.verified_human.participantCount, 3);
assert.equal(parsed.verified_human.threshold, 14);
assert.deepEqual(parsed.verified_human.items, []);
assert.equal(parsed.verified_human.agree_ratio, undefined);

const card = buildDeliberationCard(topic);
for (const output of [renderDynamicOgSvg(card), buildOgImageAlt(card)]) {
  assert.match(output, /已驗證參與者 3\/14/);
  assert.match(output, /全體意見/);
  assert.doesNotMatch(output, /%|高信任性意見|3\/30/);
}

const missing = parseDeliberationReports({ reports: {
  all_accounts: { status: 'below_threshold', threshold: 18 },
  verified_human: { status: 'below_threshold', participant_count: 0, threshold: 18 },
} });
assert.equal(missing.all_accounts.status, 'below_threshold');
assert.equal(missing.all_accounts.participantCount, null);
assert.equal(missing.all_accounts.threshold, 18);
assert.equal(missing.verified_human.participantCount, 0);

for (const report of [
  null,
  { status: 'below_threshold', participant_count: 2 },
  { status: 'below_threshold', participant_count: 2, threshold: 0 },
  { status: 'ready', cohort: 'all_accounts', participant_count: 42 },
  { status: 'under_review', cohort: 'all_accounts', reason_codes: [], participant_count: 99, threshold: 10 },
  { status: 'recomputing', cohort: 'all_accounts', reason_codes: [] },
  { status: 'insufficient', cohort: 'all_accounts', reason_codes: ['privacy'] },
]) {
  const result = parseDeliberationReports({ reports: {
    all_accounts: report, verified_human: ready('verified_human'),
  } });
  assert.equal(result.all_accounts.status, 'unavailable');
  assert.equal(result.all_accounts.participantCount, null);
  assert.deepEqual(result.all_accounts.items, []);
  assert.equal(result.verified_human.status, 'ready', 'the other cohort remains independent');
}

const inconsistent = parseDeliberationReports({
  reports: { all_accounts: ready('all_accounts', 4, 14) },
}).all_accounts;
assert.equal(inconsistent.status, 'below_threshold');
assert.deepEqual(inconsistent.items, []);

const leaked = ready('all_accounts');
leaked.items[1] = {
  statement_id: 'b', classification: null, different: null,
  reason_codes: ['privacy_suppressed'], agree_ratio: 0.9, disagree_ratio: 0.1,
};
assert.equal(parseDeliberationReports({ reports: { all_accounts: leaked } })
  .all_accounts.items[1].agree_ratio, undefined);

// Current production backend: only the legacy single report exists.
const legacyReport = ready('verified_human', 33, 25);
const legacy = parseDeliberationReports({ report: legacyReport });
assert.equal(legacy.legacy, true);
assert.equal(legacy.verified_human.status, 'ready');
assert.equal(legacy.verified_human.participantCount, 33);
assert.equal(legacy.all_accounts.status, 'unavailable');
assert.match(buildOgImageAlt(buildDeliberationCard({ title: 'T', report: legacyReport })),
  /全體意見暫時無法顯示，已驗證參與者 33\/25/);

const legacyReview = parseDeliberationReports({
  report: { ...legacyReport, status: 'under_review' },
  last_safe: legacyReport,
});
assert.equal(legacyReview.verified_human.status, 'unavailable');

// Only the settled top-level reports shape is recognized.
for (const key of ['compare', 'comparison', 'cohorts']) {
  const guessed = parseDeliberationReports({
    all: ready('all_accounts'), verified: ready('verified_human'),
    [key]: { all_accounts: ready('all_accounts'), verified_human: ready('verified_human') },
  });
  assert.equal(guessed.all_accounts.status, 'unavailable');
  assert.equal(guessed.verified_human.status, 'unavailable');
}
const presentButEmpty = parseDeliberationReports({ reports: null, report: legacyReport });
assert.equal(presentButEmpty.legacy, false);
assert.equal(presentButEmpty.verified_human.status, 'unavailable');

assert.equal(deliberationCohortLabel('all_accounts'), '全體意見');
assert.equal(deliberationCohortLabel('verified_human'), '已驗證參與者');
assert.equal(deliberationCohortLabel('all_accounts', 'en'), 'All opinions');
assert.equal(deliberationCohortLabel('verified_human', 'en'), 'Verified participants');

console.log('ok - B7 deliberation reports, pre-threshold privacy and legacy fallback');
