// Pure parser for B7 deliberation reports. Shared by OG cards and reusable by W6.
export const DELIBERATION_COHORTS = Object.freeze(['all_accounts', 'verified_human']);

export const DELIBERATION_COHORT_LABELS = Object.freeze({
  'zh-TW': Object.freeze({ all_accounts: '全體意見', verified_human: '已驗證參與者' }),
  en: Object.freeze({ all_accounts: 'All opinions', verified_human: 'Verified participants' }),
});

const isObject = (v) => v !== null && typeof v === 'object' && !Array.isArray(v);
const isCount = (v) => Number.isSafeInteger(v) && v >= 0;
const isThreshold = (v) => Number.isSafeInteger(v) && v > 0;
const isRatio = (v) => typeof v === 'number' && Number.isFinite(v) && v >= 0 && v <= 1;

export function deliberationCohortLabel(cohort, locale = 'zh-TW') {
  const labels = /^en(?:-|$)/i.test(String(locale ?? ''))
    ? DELIBERATION_COHORT_LABELS.en
    : DELIBERATION_COHORT_LABELS['zh-TW'];
  return Object.hasOwn(labels, cohort) ? labels[cohort] : '';
}

function unavailable(cohort, status = 'unavailable', reasonCodes = []) {
  return {
    cohort,
    status: 'unavailable',
    sourceStatus: status,
    participantCount: null,
    threshold: null,
    reasonCodes: Array.isArray(reasonCodes) ? reasonCodes.filter((v) => typeof v === 'string') : [],
    items: [],
  };
}

function parseItem(item) {
  if (!isObject(item)) return null;
  const base = {
    statement_id: item.statement_id,
    classification: item.classification ?? null,
    different: item.different ?? null,
    reason_codes: Array.isArray(item.reason_codes) ? [...item.reason_codes] : [],
  };
  // Privacy-suppressed items must not carry ratios.
  if (item.privacy_suppressed || item.classification == null ||
      base.reason_codes.includes('privacy_suppressed')) {
    if (item.privacy_suppressed || base.reason_codes.includes('privacy_suppressed')) {
      base.classification = null;
      base.different = null;
    }
    return base;
  }
  if (isRatio(item.agree_ratio)) base.agree_ratio = item.agree_ratio;
  if (isRatio(item.disagree_ratio)) base.disagree_ratio = item.disagree_ratio;
  return base;
}

export function parseDeliberationCohort(report, cohort, { legacy = false } = {}) {
  if (!isObject(report)) return unavailable(cohort);
  if (report.cohort != null && report.cohort !== cohort) return unavailable(cohort);
  const n = report.participant_count;
  const t = report.threshold;
  const validThreshold = isThreshold(t) ? t : null;

  if (report.status === 'below_threshold' || (legacy && report.status === 'insufficient')) {
    if (legacy && (!isCount(n) || validThreshold === null)) return unavailable(cohort, report.status, report.reason_codes);
    if (validThreshold === null) return unavailable(cohort, report.status, report.reason_codes);
    if (legacy && n >= validThreshold) {
      // Preserve the previous fallback for a legacy report awaiting publication.
      return {
        cohort, status: 'pending', sourceStatus: report.status,
        participantCount: n, threshold: validThreshold, reasonCodes: [], items: [],
      };
    }
    const below = {
      cohort,
      status: 'below_threshold',
      sourceStatus: report.status,
      participantCount: isCount(n) && n < validThreshold ? n : null,
      threshold: validThreshold,
      reasonCodes: [],
      items: [],
    };
    // The first snapshot has not run yet when neither count nor as_of is present.
    if (report.as_of != null && report.as_of !== '') below.asOf = report.as_of;
    return below;
  }

  if (report.status === 'ready') {
    if (!isCount(n) || validThreshold === null) return unavailable(cohort, report.status, report.reason_codes);
    // Never expose ratios when the published count is below the API threshold.
    if (n < validThreshold) {
      return {
        cohort, status: 'below_threshold', sourceStatus: report.status,
        participantCount: n, threshold: validThreshold, reasonCodes: [], items: [],
      };
    }
    return {
      cohort,
      status: 'ready',
      sourceStatus: report.status,
      participantCount: n,
      threshold: validThreshold,
      mode: report.mode ?? null,
      algorithmVersion: report.algorithm_version ?? null,
      asOf: report.as_of ?? null,
      reasonCodes: Array.isArray(report.reason_codes) ? [...report.reason_codes] : [],
      items: legacy && Array.isArray(report.items)
        ? report.items
        : Array.isArray(report.items) ? report.items.map(parseItem).filter(Boolean) : [],
    };
  }

  // Review, recomputation, privacy suppression and unknown states hide all data.
  return unavailable(cohort, typeof report.status === 'string' ? report.status : 'unavailable', report.reason_codes);
}

export function parseDeliberationReports(topic) {
  const data = isObject(topic) ? topic : {};
  const hasReports = data.reports !== undefined;
  const result = {};
  for (const cohort of DELIBERATION_COHORTS) {
    if (hasReports) {
      result[cohort] = parseDeliberationCohort(
        isObject(data.reports) ? data.reports[cohort] : null,
        cohort,
      );
    } else {
      const legacy = isObject(data.report) && data.report.cohort === cohort ? data.report : null;
      if (legacy && (legacy.suppressed || legacy.privacy_suppressed || legacy.privacy_suppression ||
          legacy.public === false || legacy.published === false || legacy.is_public === false)) {
        result[cohort] = unavailable(cohort);
      } else {
        result[cohort] = parseDeliberationCohort(legacy, cohort, { legacy: true });
      }
    }
  }

  // Preserve the existing privacy behavior when a legacy response is under review.
  if (!hasReports && isObject(data.report) && ['under_review', 'recomputing'].includes(data.report.status)) {
    for (const cohort of DELIBERATION_COHORTS) {
      result[cohort] = unavailable(cohort, data.report.status);
    }
  }
  return {
    legacy: !hasReports,
    all_accounts: result.all_accounts,
    verified_human: result.verified_human,
  };
}
