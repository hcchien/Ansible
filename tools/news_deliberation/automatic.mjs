import { candidates, check, digest, pages, snapshot, validEvent } from './feed.mjs';
import { model, promptVersion, parseResult, requestBody } from './gemini.mjs';
import { validate } from './model.mjs';

export function selectTopic(titles) {
  const sensitive =
    /涉案|性平|性侵|性騷|羈押|交保|自殺|命案|墜谷|身亡|撞死|嫌犯|被害|具名|通緝|判刑|賄選|死亡|陳屍/;
  const policy =
    /試辦|試行|草案|修法|法案|條例|補助|政策|調漲|減稅|預算|規劃|放寬|管制|改革|公共運輸|長照|托育|社宅|最低工資/;
  if (titles.some((t) => sensitive.test(t)) || titles.filter((t) => policy.test(t)).length < 2)
    return null;
  return '請根據多家標題共同涉及的公共政策，自行選出一項具體且可表態的制度選擇。把替代方案標為提案，勿評論個人、判斷真偽或給予醫療建議。';
}

export function assemble(result, s) {
  const proposal = parseResult(result);
  check(Array.isArray(proposal.evidence_refs), 'invalid_citation');
  const context = proposal.evidence_refs
    .map((k) => {
      check(typeof k === 'string' && Object.hasOwn(s.evidence, k), 'invalid_citation');
      return '[' + k + '] ' + s.evidence[k].text;
    })
    .join(' ／ ');
  return validate({ ...proposal, context, language: 'zh-TW', duplicate_candidates: [] }, s.evidence);
}

// Keep draft invalidation and the acknowledged cursor in the same transaction.
export async function reconcile(db, get) {
  await db.query(
    "UPDATE editorial.drafts SET state='invalid',body=NULL WHERE state='needs_review' AND expires_at<=now()",
  );
  let cursor = (await db.query('SELECT cursor_token FROM editorial.sync')).rows[0].cursor_token;
  for (let attempt = 0; attempt < 2; attempt++) {
    try {
      const events = [];
      for await (const page of pages(get, '/v1/events', cursor)) {
        for (const e of page.items) {
          check(validEvent(e) && ['active', 'merged', 'retracted'].includes(e.state), 'bad_event');
          events.push({
            id: e.event_id,
            rev: e.revision,
            active: e.state === 'active' && Date.parse(e.valid_until) > Date.now(),
          });
        }
        cursor = page.cursor;
      }
      await db.query('BEGIN');
      try {
        const changes = await db.query(
          `UPDATE editorial.drafts d SET state='invalid',body=NULL
 WHERE state='needs_review' AND (EXISTS(SELECT 1 FROM jsonb_to_recordset($1) AS e(id uuid,rev bigint,active boolean)
 WHERE e.id=d.event_id AND (e.rev>d.revision OR (e.rev=d.revision AND NOT e.active)))
 OR ($2 AND NOT EXISTS(SELECT 1 FROM jsonb_to_recordset($1) AS e(id uuid,rev bigint,active boolean)
 WHERE e.id=d.event_id AND e.rev=d.revision AND e.active)))`,
          [JSON.stringify(events), attempt === 1],
        );
        await db.query('UPDATE editorial.sync SET cursor_token=$1', [cursor]);
        await db.query('COMMIT');
        return changes.rowCount;
      } catch (e) {
        await db.query('ROLLBACK');
        throw e;
      }
    } catch (e) {
      if (!cursor || attempt || e.message !== 'expired_cursor') throw e;
      cursor = '';
    }
  }
}

// Only match a phrase corroborated by independent publishers on BOTH sides.
// Index approved headlines, never the model's proposed title or reviewer notes.
export function sharedPhrases(evidence) {
  const first = new Map();
  const repeated = new Set();
  for (const { group, text } of Object.values(evidence)) {
    if (!group || !text) continue;
    for (const run of text.normalize('NFKC').match(/\p{Script=Han}{8,}/gu) || []) {
      const chars = [...run];
      for (let i = 8; i <= chars.length; i++) {
        const phrase = chars.slice(i - 8, i).join('');
        if (!first.has(phrase)) first.set(phrase, group);
        else if (first.get(phrase) !== group) repeated.add(phrase);
      }
    }
  }
  return repeated;
}

export async function automatic(db, get, sources, batch, infer) {
  check(/^mesh-feed-batch-[a-z0-9-]+$/.test(batch), 'missing_batch');
  check(
    (await db.query('SELECT pg_try_advisory_lock(39192983) AS locked')).rows[0].locked,
    'already_running',
  );
  // A single fresh connection holds the session lock until the job exits.
  const invalidated = await reconcile(db, get);
  const list = await candidates(get);
  const closed = new Set((await db.query(
    'SELECT event_id FROM public.closed_editorial_events WHERE event_id = ANY($1::uuid[])',
    [list.map(e => e.event_id)],
  )).rows.map(r => r.event_id));
  const known = new Set();
  const remember = phrases => { for (const phrase of phrases) known.add(phrase); };
  const existing = await db.query(
    `SELECT body->'evidence' AS evidence FROM editorial.drafts
     WHERE state='needs_review' AND expires_at>now() AND created_at>now()-interval '72 hours'`,
  );
  for (const row of existing.rows) remember(sharedPhrases(row.evidence || {}));
  const stats = {
    closed: 0,
    similar: 0,
    batch,
    invalidated,
    candidates: list.length,
    attempts: 0,
    created: 0,
    skipped: 0,
    failed: 0,
  };
  for (const e of list.slice(0, 25)) {
    if (stats.attempts >= 2) break;
    if (closed.has(e.event_id)) {
      stats.closed++;
      stats.skipped++;
      continue;
    }
    const policy = { event: e.event_id, revision: e.revision, sources };
    let s;
    try {
      s = await snapshot(get, policy);
    } catch (err) {
      if (
        ![
          'candidate_changed',
          'stale_page',
          'unsafe_evidence',
          'insufficient_publishers',
          'insufficient_evidence',
          'invalid_link',
          'publisher_mismatch',
        ].includes(err.message)
      )
        throw err;
      stats.skipped++;
      continue;
    }
    const titles = Object.values(s.evidence).map((d) => d.text);
    const topic = selectTopic(titles);
    if (!topic) {
      stats.skipped++;
      continue;
    }
    const phrases = sharedPhrases(s.evidence);
    if ([...phrases].some(phrase => known.has(phrase))) {
      stats.similar++;
      stats.skipped++;
      continue;
    }
    const args = [s.event, s.revision, batch];
    const reserve = await db.query(
      `INSERT INTO editorial.attempts(event_id,revision,batch_execution)
 SELECT $1,$2,$3 WHERE NOT EXISTS (SELECT 1 FROM editorial.drafts WHERE state='needs_review' AND (event_id=$1 OR fingerprint=$4))
 AND NOT EXISTS (SELECT 1 FROM public.closed_editorial_events WHERE event_id=$1)
 AND (SELECT count(*) FROM editorial.attempts WHERE event_id=$1 AND revision=$2)<2
 AND (SELECT count(*) FROM editorial.attempts WHERE batch_execution=$3)<2
 AND (SELECT count(*) FROM editorial.attempts WHERE started_at>=date_trunc('day',now(),'Asia/Taipei'))<12
 ON CONFLICT DO NOTHING`,
      [...args, s.fingerprint],
    );
    if (!reserve.rowCount) {
      stats.skipped++;
      continue;
    }
    stats.attempts++;
    let status = 'failed';
    try {
      const result = await infer(requestBody({ topic, titles }));
      const response = assemble(result, s);
      check(
        digest(await snapshot(get, policy)) === digest(s) && s.expiry > Date.now(),
        'stale_evidence',
      );
      const draft = {
        ...s,
        ...response,
        state: 'needs_review',
        ai_assisted: true,
        model_version: model,
        prompt_version: promptVersion,
        generated_at: new Date().toISOString(),
        batch_execution: batch,
        selection_version: 'policy-v1',
      };
      const insert = await db.query(
        `INSERT INTO editorial.drafts(event_id,revision,batch_execution,fingerprint,body,expires_at,state)
 SELECT $1,$2,$3,$4,$5,$6,'needs_review' WHERE $6::timestamptz>now()
 AND NOT EXISTS (SELECT 1 FROM public.closed_editorial_events WHERE event_id=$1)
 AND NOT EXISTS(SELECT 1 FROM editorial.drafts WHERE state='needs_review' AND
 (body->>'title'=$7 OR body->>'anchor_text'=$8))
 ON CONFLICT(event_id) DO UPDATE SET revision=excluded.revision,batch_execution=excluded.batch_execution,
 fingerprint=excluded.fingerprint,body=excluded.body,expires_at=excluded.expires_at,state='needs_review',created_at=now()
 WHERE editorial.drafts.state='invalid' AND editorial.drafts.revision<excluded.revision`,
        [...args, s.fingerprint, draft, new Date(s.expiry), response.title, response.anchor_text],
      );
      if (insert.rowCount) {
        status = 'needs_review';
        remember(phrases);
        stats.created++;
      } else {
        status = 'duplicate';
        stats.skipped++;
      }
    } catch (err) {
      stats.failed++;
      status = /^[a-z0-9_]{1,40}$/.test(err.message) ? err.message : 'failed';
      console.error(JSON.stringify({ reason: status, code: err.code?.slice(0, 8) }));
    } finally {
      await db.query(
        'UPDATE editorial.attempts SET result=$4 WHERE event_id=$1 AND revision=$2 AND batch_execution=$3',
        [...args, status],
      );
    }
  }
  return stats;
}
