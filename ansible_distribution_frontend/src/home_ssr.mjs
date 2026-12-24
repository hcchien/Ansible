import { createGzip, constants } from 'node:zlib';
import { readFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { buildAppViewModel, PAGE_IDS } from './state_model.mjs';
import { renderPageBody } from './forum_page_renderers.mjs';
import { renderAppShell } from './forum_shell_renderer.mjs';
import { getCurrentLocale, setCurrentLocale } from './web_i18n.mjs';

const maxBytes = 512 * 1024;

// Use the same moderated, light public page as the browser. Never forward
// browser headers, account identifiers, query parameters or cookies.
async function publicPage(origin, signal) {
  const url = new URL('/api/v1/explore?limit=10&include_engagement=false', origin);
  const response = await fetch(url, { signal, redirect: 'error', credentials: 'omit' });
  if (response.status === 408 || response.status === 504) {
    await response.body?.cancel();
    return { unavailable: true };
  }
  if (!response.ok || Number(response.headers.get('content-length')) > maxBytes) {
    await response.body?.cancel();
    return null;
  }
  let size = 0;
  const chunks = [];
  for await (const chunk of response.body) {
    size += chunk.length;
    if (size > maxBytes) return null;
    chunks.push(chunk);
  }
  const page = JSON.parse(Buffer.concat(chunks).toString('utf8'));
  if (!Array.isArray(page?.items) || page.items.length > 10 || !page.items.every(item =>
    item?.visibility === 'public' && item.sig_verified === true && !item.deleted && !item.removed &&
    ['thread', 'post', 'murmur', 'note'].includes(item.entity_type) && typeof item.entity_id === 'string'
  )) return null;
  return { items: page.items, next_cursor: page.next_cursor ?? null, has_more: page.has_more === true };
}

// One in-flight public read per frontend instance. Do not cache a completed
// result: fresh requests must see the current visibility and moderation state.
export function createHomeFeedReader(origin) {
  let current = null;

  return function subscribe() {
    if (!current) {
      const controller = new AbortController();
      const signal = AbortSignal.any([controller.signal, AbortSignal.timeout(2000)]);
      const flight = { controller, subscribers: 0 };
      flight.result = publicPage(origin, signal)
        .catch(() => signal.aborted ? { unavailable: true } : null)
        .finally(() => {
          if (current === flight) current = null;
        });
      current = flight;
    }
    const flight = current;
    flight.subscribers++;
    let released = false;
    return {
      result: flight.result,
      release() {
        if (released) return;
        released = true;
        if (--flight.subscribers === 0 && current === flight) {
          current = null;
          flight.controller.abort();
        }
      },
    };
  };
}

function pageData(page) {
  const json = JSON.stringify(page).replaceAll('<', '\\u003c');
  return '<script type="application/json" id="elix-home-data">' + json + '</script>';
}

async function publicHighlights(origin) {
  try {
    const res = await fetch(new URL('/api/v3/deliberations/highlights', origin), {
      credentials: 'omit', redirect: 'error', signal: AbortSignal.timeout(350),
    });
    if (res.ok) return await res.json();
    await res.body?.cancel();
  } catch { /* The client can retry without blocking the feed. */ }
  return null;
}

function preview(page, locale, highlights) {
  // The shared UI translator is synchronous. Restore it before yielding to any other request.
  const previous = getCurrentLocale();
  try {
    setCurrentLocale(locale);
    const viewModel = buildAppViewModel({
      route: { pageId: PAGE_IDS.home, params: {} },
      forum: { publicFeed: { items: page.items.slice(0, 6) } },
    });
    const shell = renderAppShell({ viewModel, bodyHtml: renderPageBody(viewModel, { highlights, hideFeaturedConsensus: true }) });
    return '<div id="forum-root" class="app-shell"><div data-home-preview>' + shell +
      '</div></div>' + pageData(page);
  } finally {
    setCurrentLocale(previous);
  }
}

export async function streamHome(response, context, headers, locale, gzip) {
  const template = await readFile(resolve(context.rootDir, 'index.html'), 'utf8');
  const start = template.indexOf('<div id="forum-root"');
  const scripts = template.indexOf('<script src=', start);
  const end = template.indexOf('</body>', scripts);
  if (start < 0 || scripts < 0 || end < 0) return false;
  if (response.destroyed) return true;
  const { result, release } = context.readHomeFeed();
  response.once('close', release);
  response.writeHead(200, {
    ...headers, 'content-type': 'text/html; charset=utf-8', 'cache-control': 'private, no-store',
    vary: 'Accept-Language, Accept-Encoding, Cookie', ...(gzip ? { 'content-encoding': 'gzip' } : {}),
  });
  const out = gzip ? createGzip({ level: 4 }) : response;
  if (gzip) {
    out.on('error', () => response.destroy());
    response.once('close', () => out.destroy());
    out.pipe(response);
  }
  // Module scripts defer execution until parsing completes. Start their download
  // and the runtime config now, in parallel with the public read.
  out.write(template.slice(0, start).replace(/<html lang="[^"]*"/, '<html lang="' + locale + '"') +
    template.slice(scripts, end));
  if (gzip) out.flush(constants.Z_SYNC_FLUSH);
  // Flush the loading shell at the soft deadline, but keep the original
  // public read. A late result travels in this response, never a second GET.
  const loading = template.slice(start, scripts);
  let flushed = false;
  const timer = setTimeout(() => {
    if (response.destroyed) return;
    flushed = true;
    out.write(loading);
    if (gzip) out.flush(constants.Z_SYNC_FLUSH);
  }, 450);
  const [page, highlights] = await Promise.all([
    result, context.discussionPilots ? publicHighlights(context.relayBaseUrl) : null,
  ]);
  response.off('close', release);
  release();
  clearTimeout(timer);
  if (response.destroyed) return true;
  let body = flushed ? '' : loading;
  if (page?.unavailable) {
    body += pageData(page);
  } else if (page) {
    if (flushed) body = pageData(page);
    else {
      try { body = preview(page, locale, highlights); } catch { body += pageData(page); }
    }
  } else if (flushed) {
    // The normal feed error UI offers an explicit retry after the hard deadline.
    body += pageData({ unavailable: true });
  }
  out.end(body + template.slice(end));
  return true;
}
