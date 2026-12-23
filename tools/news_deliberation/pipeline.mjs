import { DatabaseSync } from 'node:sqlite';
import { check, digest, pages, safe, snapshot, validEvent } from './feed.mjs';
import { prompt, promptVersion, validate } from './model.mjs';

const norm = (s) =>
  s
    .normalize('NFKC')
    .replace(/[\p{P}\s]/gu, '')
    .toLowerCase();
function transaction(db, fn) {
  db.exec('BEGIN IMMEDIATE');
  try {
    const result = fn();
    db.exec('COMMIT');
    return result;
  } catch (e) {
    db.exec('ROLLBACK');
    throw e;
  }
}

// A local staging area for one feed origin. Never opens the Elix or news DB.
export function store(path, origin) {
  const db = new DatabaseSync(path);
  db.exec(`
    PRAGMA secure_delete=ON;
    PRAGMA busy_timeout=5000;
    CREATE TABLE IF NOT EXISTS sync(id INTEGER PRIMARY KEY,origin TEXT,cursor TEXT);
    CREATE TABLE IF NOT EXISTS events(id TEXT PRIMARY KEY,rev INTEGER,state TEXT,expiry INTEGER);
    CREATE TABLE IF NOT EXISTS tasks(
      id TEXT PRIMARY KEY, board TEXT, topic TEXT, event TEXT, rev INTEGER, expiry INTEGER,
      state TEXT, attempts INTEGER, started INTEGER, reason TEXT, body TEXT
    );
    CREATE TABLE IF NOT EXISTS usage(day TEXT PRIMARY KEY,calls INTEGER);
  `);
  db.prepare("INSERT OR IGNORE INTO sync VALUES(1,?,'')").run(origin);
  check(db.prepare('SELECT origin FROM sync').get().origin === origin, 'wrong_origin');
  return db;
}

export async function sync(db, get, clock = Date.now) {
  const invalidate = db.prepare(`UPDATE tasks SET state='invalid', body=NULL,reason='evidence_changed'
    WHERE state IN ('running','needs_review','failed') AND (expiry<=? OR NOT EXISTS
      (SELECT 1 FROM events WHERE events.id=tasks.event AND events.rev=tasks.rev
      AND events.state='active' AND events.expiry>?))`);
  const put = db.prepare(`INSERT INTO events VALUES(?,?,?,?) ON CONFLICT(id) DO UPDATE
    SET rev=excluded.rev,state=excluded.state,expiry=excluded.expiry WHERE excluded.rev>=events.rev`);
  let count = 0;
  const expire = () =>
    db
      .prepare(
        "UPDATE tasks SET state='invalid',body=NULL,reason='expired' WHERE expiry<=? AND state!='invalid'",
      )
      .run(clock());
  expire();
  for (let attempt = 0; attempt < 2; attempt++) {
    let cursor = db.prepare('SELECT cursor FROM sync').get().cursor;
    try {
      for await (const page of pages(get, '/v1/events', cursor)) {
        transaction(db, () => {
          check(db.prepare('SELECT cursor FROM sync').get().cursor === cursor, 'sync_conflict');
          for (const e of page.items) {
            check(validEvent(e) && ['active', 'merged', 'retracted'].includes(e.state), 'bad_event');
            const expiry = Date.parse(e.valid_until);
            check(e.state !== 'active' || Number.isFinite(expiry), 'bad_expiry');
            put.run(e.event_id, e.revision, e.state, expiry || 0);
          }
          invalidate.run(clock(), clock());
          db.prepare('UPDATE sync SET cursor=?').run(page.cursor);
        });
        cursor = page.cursor;
        count += page.items.length;
      }
      return count;
    } catch (err) {
      if (err.message !== 'expired_cursor' || attempt || !cursor) throw err;
      transaction(db, () => {
        check(db.prepare('SELECT cursor FROM sync').get().cursor === cursor, 'sync_conflict');
        db.exec("DELETE FROM events; UPDATE sync SET cursor='';");
        invalidate.run(clock(), clock());
      });
    }
  }
}

function requireCurrent(db, s, now) {
  check(
    s.expiry > now &&
      db
        .prepare("SELECT 1 FROM events WHERE id=? AND rev=? AND state='active' AND expiry>?")
        .get(s.event, s.revision, now),
    'inactive_event',
  );
}

export async function generate(db, get, policy, model, version, clock = Date.now) {
  const { board, topic, existing, sources } = policy;
  check(policy.allow_gemini_titles === true, 'gemini_processing_not_approved');
  check(
    typeof board === 'string' &&
      /^[a-z][a-z0-9_-]{0,63}$/.test(board) &&
      Array.isArray(existing) &&
      Array.isArray(sources) &&
      sources.every((s) => safe(s.id) && safe(s.group)) &&
      new Set(sources.map((s) => s.id)).size === sources.length,
    'invalid_policy',
  );
  const clash = (value) =>
    existing.some((i) => [i.title, i.anchor_text].some((t) => t && norm(t) === norm(value)));
  check(!clash(topic), 'existing_issue');
  await sync(db, get, clock);
  const s = await snapshot(get, policy, clock());
  const input = prompt(topic, s.evidence);
  const id = digest([board, norm(topic), s.event, s.fingerprint]);
  const now = clock();
  const cached = transaction(db, () => {
    requireCurrent(db, s, now);
    const row = db.prepare('SELECT * FROM tasks WHERE id=?').get(id);
    if (row?.state === 'needs_review' && row.rev === s.revision) {
      const draft = JSON.parse(row.body);
      check(
        draft.model_version === version && draft.prompt_version === promptVersion,
        'different_model',
      );
      check(
        Object.keys(s).every((k) => digest(draft[k]) === digest(s[k])),
        'stale_evidence',
      );
      check(!clash(draft.title) && !clash(draft.anchor_text), 'existing_issue');
      return draft;
    }
    check(!row || row.state !== 'running' || row.started < now - 780000, 'already_running');
    check(!row || row.rev !== s.revision || row.attempts < 2, 'attempt_limit');
    check(
      !db
        .prepare(
          "SELECT 1 FROM tasks WHERE board=? AND (event=? OR topic=?) AND id!=? AND state IN ('running','needs_review')",
        )
        .get(board, s.event, norm(topic), id),
      'duplicate_candidate',
    );
    const day = new Date(now).toISOString().slice(0, 10);
    db.prepare('INSERT INTO usage VALUES(?,1) ON CONFLICT(day) DO UPDATE SET calls=calls+1').run(day);
    check(db.prepare('SELECT calls FROM usage WHERE day=?').get(day).calls <= 12, 'daily_budget');
    db.prepare("INSERT OR REPLACE INTO tasks VALUES(?,?,?,?,?,?,'running',?,?,NULL,NULL)").run(
      id,
      board,
      norm(topic),
      s.event,
      s.revision,
      s.expiry,
      row?.rev === s.revision ? row.attempts + 1 : 1,
      now,
    );
  });
  if (cached) return cached;

  try {
    const response = validate(await model(input, s.evidence, s.expiry), s.evidence);
    check(!clash(response.title) && !clash(response.anchor_text), 'existing_issue');
    const fresh = await snapshot(get, policy, clock());
    check(digest(fresh) === digest(s), 'stale_evidence');
    const draft = {
      id,
      board,
      topic,
      state: 'needs_review',
      ai_assisted: true,
      model_version: version,
      prompt_version: promptVersion,
      generated_at: new Date(clock()).toISOString(),
      ...s,
      ...response,
    };
    transaction(db, () => {
      requireCurrent(db, s, clock());
      const updated = db
        .prepare(
          "UPDATE tasks SET state='needs_review',body=? WHERE id=? AND state='running' AND started=?",
        )
        .run(JSON.stringify(draft), id, now);
      check(updated.changes === 1, 'stale_job');
    });
    return draft;
  } catch (err) {
    const code = /^[a-z_]{2,40}$/.test(err.message) ? err.message : 'generation_failed';
    db.prepare(
      "UPDATE tasks SET state='failed',reason=? WHERE id=? AND started=? AND state='running'",
    ).run(code, id, now);
    throw err;
  }
}
