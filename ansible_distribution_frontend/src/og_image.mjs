import { escapeHtml } from './og_meta.mjs';

/**
 * Dynamic Open Graph preview image renderer (1200x630 SVG) & SSR readable
 * markup helper for Threads / LINE / PTT link sharing (V3 Phase 3).
 *
 * Zero external dependencies — renders crisp, XML-escaped cards on demand.
 */

export function parseOgImagePath(pathname) {
  const segments = String(pathname ?? '')
    .split('/')
    .filter(Boolean)
    .map((s) => {
      try {
        return decodeURIComponent(s);
      } catch {
        return s;
      }
    });

  // /og/boards/:boardId.svg
  if (segments.length === 3 && segments[0] === 'og' && segments[1] === 'boards' && segments[2].endsWith('.svg')) {
    return {
      kind: 'board',
      boardId: segments[2].slice(0, -4),
    };
  }

  // /og/boards/:boardId/threads/:threadId.svg
  if (
    segments.length === 5 &&
    segments[0] === 'og' &&
    segments[1] === 'boards' &&
    segments[3] === 'threads' &&
    segments[4].endsWith('.svg')
  ) {
    return {
      kind: 'thread',
      boardId: segments[2],
      threadId: segments[4].slice(0, -4),
    };
  }

  return null;
}

export function buildDynamicOgImageUrl(descriptor, origin) {
  if (!origin || !descriptor) return null;
  if (descriptor.kind === 'board') {
    return `${origin}/og/boards/${encodeURIComponent(descriptor.boardId)}.svg`;
  }
  if (descriptor.kind === 'thread') {
    return `${origin}/og/boards/${encodeURIComponent(descriptor.boardId)}/threads/${encodeURIComponent(descriptor.threadId)}.svg`;
  }
  return null;
}

export function renderDynamicOgSvg({
  title,
  subtitle = '',
  boardLabel = 'Elix',
  tierBadge = '真人驗證討論區',
}) {
  const safeBoard = escapeHtml(truncate(boardLabel, 32));
  const safeTier = escapeHtml(truncate(tierBadge, 28));
  const titleLines = wrapText(String(title ?? 'Elix'), 24, 2).map(escapeHtml);
  const subLines = wrapText(String(subtitle ?? ''), 38, 2).map(escapeHtml);

  const titleSvg = titleLines
    .map(
      (line, idx) =>
        `<text x="72" y="${250 + idx * 66}" font-family="-apple-system, BlinkMacSystemFont, 'Noto Sans TC', sans-serif" font-size="50" font-weight="700" fill="#17161B">${line}</text>`,
    )
    .join('\n  ');

  const subSvg = subLines
    .map(
      (line, idx) =>
        `<text x="72" y="${410 + idx * 38}" font-family="-apple-system, BlinkMacSystemFont, 'Noto Sans TC', sans-serif" font-size="26" fill="#52505D">${line}</text>`,
    )
    .join('\n  ');

  return `<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="630" viewBox="0 0 1200 630">
  <defs>
    <linearGradient id="bg" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0%" stop-color="#FAF9F5"/>
      <stop offset="100%" stop-color="#EFEBF9"/>
    </linearGradient>
  </defs>
  <rect width="1200" height="630" fill="url(#bg)"/>
  <rect x="44" y="44" width="1112" height="542" rx="28" fill="#FFFFFF" stroke="#E4DFF2" stroke-width="2"/>
  <rect x="72" y="88" width="240" height="44" rx="22" fill="#6D5BD0" fill-opacity="0.12"/>
  <text x="96" y="117" font-family="-apple-system, BlinkMacSystemFont, 'Noto Sans TC', sans-serif" font-size="22" font-weight="600" fill="#5A47C2">${safeBoard}</text>
  <rect x="332" y="88" width="260" height="44" rx="22" fill="#0F766E" fill-opacity="0.10"/>
  <text x="356" y="117" font-family="-apple-system, BlinkMacSystemFont, 'Noto Sans TC', sans-serif" font-size="20" font-weight="600" fill="#0F766E">${safeTier}</text>
  ${titleSvg}
  ${subSvg}
  <line x1="72" y1="506" x2="1128" y2="506" stroke="#ECE9F6" stroke-width="2"/>
  <text x="72" y="552" font-family="-apple-system, BlinkMacSystemFont, 'Noto Sans TC', sans-serif" font-size="24" font-weight="700" fill="#17161B">Elix · 閱讀與交流觀點的社群討論區</text>
  <text x="860" y="552" font-family="ui-monospace, SFMono-Regular, monospace" font-size="20" fill="#6D5BD0">did:elix · Audit Log</text>
</svg>`;
}

/**
 * Injects crawler/no-JS readable SSR content inside `<div id="app">` so
 * crawlers and zero-JS readers see the full title, description, and Audit Log
 * link immediately, while the client SPA hydrates over it seamlessly.
 */
export function injectSsrPreview(html, { title, description, boardId }) {
  const safeTitle = escapeHtml(title ?? 'Elix');
  const safeDesc = escapeHtml(description ?? '');
  const auditHref = boardId ? `/api/v1/boards/${encodeURIComponent(boardId)}/audit-log` : null;
  const ssrBlock = `<main data-ssr-preview="true"><h1>${safeTitle}</h1><p>${safeDesc}</p>${
    auditHref ? `<p><a href="${escapeHtml(auditHref)}">版主公開操作日誌 (Audit Log)</a></p>` : ''
  }</main>`;

  const shell = /(<div id="forum-root"[^>]*>)<main[^>]*>[\s\S]*?<\/main>/i;
  if (shell.test(html)) return html.replace(shell, (_, root) => root + ssrBlock);
  const target = /<div\s+id=["']app["'][^>]*><\/div>/i;
  if (target.test(html)) {
    return html.replace(target, () => `<div id="app">${ssrBlock}</div>`);
  }
  return html;
}

function truncate(text, max) {
  const s = String(text ?? '').trim();
  return s.length > max ? `${s.slice(0, max - 1)}…` : s;
}

function wrapText(text, charsPerLine, maxLines) {
  const clean = String(text ?? '').replace(/\s+/g, ' ').trim();
  if (!clean) return [];
  const lines = [];
  let rest = clean;
  while (rest.length > 0 && lines.length < maxLines) {
    if (rest.length <= charsPerLine || lines.length === maxLines - 1) {
      lines.push(truncate(rest, charsPerLine));
      break;
    }
    lines.push(rest.slice(0, charsPerLine));
    rest = rest.slice(charsPerLine).trimStart();
  }
  return lines;
}
