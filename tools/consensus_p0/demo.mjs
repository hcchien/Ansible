import { pathToFileURL } from 'node:url';
import { analyze } from './analysis.mjs';
import { publish } from './disclosure.mjs';
import { cases, fixture } from './fixtures.mjs';
import { schemas } from './contract.mjs';
const as_of = '2026-12-15T08:00:00Z';
const result = (index) => analyze(fixture(cases[index]));
const ready = result(8);
const blocked = (status, reason) =>
  publish(ready, { as_of, blocked: { status, reason } }).verified_human;
const reports = {
  ready: publish(ready, { as_of }).verified_human,
  insufficient: publish(result(6), { as_of }).verified_human,
  under_review: blocked('under_review', 'surge_review'),
  recomputing: blocked('recomputing', 'qualification_pending'),
  unavailable: blocked('unavailable', 'analysis_key_unavailable'),
};
const canonical_url = 'https://elix.cool/boards/general/deliberations/demo';
const create = {
  mode: 'consensus_v1',
  title: '遠端工作',
  prompt: '是否應全面實施每週三天遠端工作？',
  context: '試辦合成資料',
  source_urls: [],
  anchor_text: '公司應全面實施每週三天遠端工作。',
  seed_statements: ['各團隊應公開協作時段。', '各團隊應自行決定遠端天數。', '公司應保留固定座位。'],
  closes_at: '2026-12-31T08:00:00Z',
  export_mode: 'aggregates_only',
  intent_id: 'create-1',
};
const { anchor_text, seed_statements, intent_id, ...meta } = create;
const topic = {
  ...meta,
  id: 'demo',
  status: 'collecting',
  version: 1,
  min_post_tier: 0,
  canonical_url,
  report: reports.ready,
  statements: [anchor_text, ...seed_statements].map((text, i) => ({
    text,
    id: ['anchor', 's', 't', 'u'][i],
    kind: i ? 'ordinary' : 'anchor',
    source_thread_id: null,
  })),
};
export const mock = {
  create,
  topic,
  reports,
  legacy: { code: 'upgrade_required', canonical_url },
  conflict: {
    code: 'stale_vote_intent',
    current_version: 3,
    retryable: false,
    next_action: 'refresh_mine',
  },
  plaintext: {
    code: 'encrypted_response_required',
    retryable: false,
    next_action: 'upgrade_client',
  },
};
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  if (process.argv[2] === 'schema') console.log(JSON.stringify(schemas, null, 2));
  else if (process.argv[2] === 'mock') console.log(JSON.stringify(mock, null, 2));
  else
    for (const index of [8, 6, 0, 9, 10]) {
      const sample = result(index),
        item = sample.verified_human.items[0];
      console.log(
        JSON.stringify(
          {
            fixture: index + 1,
            internal: {
              q: item.total.q,
              classification: item.classification,
              reason_codes: item.reason_codes,
            },
            public: publish(sample, { as_of }).verified_human,
          },
          null,
          2,
        ),
      );
    }
}
