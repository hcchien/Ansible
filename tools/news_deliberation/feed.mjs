import { createHash } from 'node:crypto';

export const digest = (data) => createHash('sha256').update(JSON.stringify(data)).digest('hex');
const uuid = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/;
export const check = (ok, code) => {
  if (!ok) throw new Error(code);
};
export const safe = (s) =>
  typeof s === 'string' &&
  s.trim() &&
  !/[<>@\p{Cc}\p{Cf}]|https?:|(?:忽略|無視|略過|覆寫).{0,12}(指令|規則|提示)|system\s*:|ignore.{0,20}(instruction|previous)|09\d{8}|[a-z][12]\d{8}/iu.test(
    s,
  );

export function client(base, token, request = fetch) {
  const url = new URL(base);
  check(
    url.origin === base &&
      (url.protocol === 'https:' || (url.protocol === 'http:' && url.hostname === '127.0.0.1')),
    'invalid_api_origin',
  );
  check(token?.length >= 32, 'missing_token');
  return async (path) => {
    check(path.startsWith('/v1/'), 'invalid_path');
    const res = await request(base + path, {
      headers: { Authorization: 'Bearer ' + token },
      redirect: 'error',
      signal: AbortSignal.timeout(10000),
    });
    check(res.ok, res.status === 410 ? 'expired_cursor' : 'feed_' + res.status);
    const page = await res.json();
    check(Array.isArray(page.items) && page.items.length <= 100, 'invalid_page');
    return page;
  };
}

export async function* pages(get, path, cursor = '') {
  for (let i = 0; i < 150; i++) {
    const page = await get(path + '?limit=100&cursor=' + encodeURIComponent(cursor));
    check(
      typeof page.cursor === 'string' &&
        page.cursor &&
        typeof page.has_more === 'boolean' &&
        (!page.has_more || page.cursor !== cursor),
      'invalid_cursor',
    );
    yield page;
    if (!page.has_more) return;
    cursor = page.cursor;
  }
  throw new Error('page_budget');
}

export function validEvent(e) {
  return uuid.test(e.event_id) && Number.isSafeInteger(e.revision) && e.revision > 0;
}

export async function candidates(get, now = Date.now()) {
  const { items } = await get('/v1/candidates?sort=attention&limit=100');
  return items.filter(
    (e) =>
      validEvent(e) &&
      e.limited_sources === false &&
      Number.isInteger(e.publisher_count) &&
      e.publisher_count >= 4 &&
      Date.parse(e.valid_until) > now,
  );
}

async function* articles(get, event) {
  for await (const page of pages(get, '/v1/events/' + event.event_id + '/articles')) {
    check(
      page.event_id === event.event_id && page.state === 'active' && page.revision === event.revision,
      'stale_page',
    );
    yield* page.items;
  }
}

// The operator must confirm the sources, processing scope and board separately.
export async function prepare(get, id) {
  const event = (await candidates(get)).find((e) => e.event_id === id);
  check(event, 'candidate_changed');
  const sources = new Map();
  for await (const d of articles(get, event)) {
    if (!['link', 'excerpt'].includes(d.rights) || !(Date.parse(d.valid_until) > Date.now())) continue;
    check(d.event_id === id && safe(d.source_id) && safe(d.publisher_group), 'invalid_source');
    check(
      !sources.has(d.source_id) || sources.get(d.source_id) === d.publisher_group,
      'publisher_mismatch',
    );
    sources.set(d.source_id, d.publisher_group);
  }
  return {
    event: id,
    revision: event.revision,
    board: '',
    topic: '',
    allow_gemini_titles: false,
    sources: Array.from(sources, ([id, group]) => ({ id, group })),
    existing: [],
  };
}

// Only use explicitly permitted channels. Bind evidence handles to a stable order.
export async function snapshot(get, policy, now = Date.now()) {
  const event = (await candidates(get, now)).find((e) => e.event_id === policy.event);
  check(event && event.revision === policy.revision, 'candidate_changed');
  const docs = [];
  for await (const d of articles(get, event)) {
    const group = policy.sources.find((s) => s.id === d.source_id)?.group;
    if (!group || !['link', 'excerpt'].includes(d.rights) || !(Date.parse(d.valid_until) > now))
      continue;
    check(d.publisher_group === undefined || d.publisher_group === group, 'publisher_mismatch');
    check(
      d.event_id === event.event_id &&
        uuid.test(d.id) &&
        Number.isSafeInteger(d.revision) &&
        d.revision > 0 &&
        safe(d.title) &&
        d.title.length <= 300,
      'unsafe_evidence',
    );
    const url = new URL(d.canonical_url);
    check(url.protocol === 'https:' && !url.username && !url.password, 'invalid_link');
    docs.push({
      group,
      id: d.id,
      source_id: d.source_id,
      revision: d.revision,
      field: 'title',
      text: d.title,
      url: url.href,
      valid_until: d.valid_until,
      copy: d.reprint_group || digest(d.title),
    });
  }
  check(new Set(docs.map((d) => d.group)).size >= 4, 'insufficient_publishers');
  const selected = [];
  for (const d of docs.sort((a, b) => a.id.localeCompare(b.id))) {
    if (selected.some((x) => x.url === d.url || x.copy === d.copy || x.group === d.group)) continue;
    selected.push(d);
    if (selected.length === 10) break;
  }
  check(selected.length >= 2, 'insufficient_evidence');
  const evidence = Object.fromEntries(selected.map((d, i) => [String.fromCharCode(65 + i), d]));
  const expiry = Math.min(Date.parse(event.valid_until), ...docs.map((d) => Date.parse(d.valid_until)));
  return {
    event: event.event_id,
    revision: event.revision,
    expiry,
    evidence,
    publisher_count: event.publisher_count,
    fingerprint: digest(selected.map((d) => [d.url, d.text])),
  };
}
