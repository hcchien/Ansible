import { escapeHtml } from './og_meta.mjs';
import { OG_THEME } from './og_theme.mjs';

/**
 * Dynamic Open Graph preview image template (1200x630 SVG, internal) & SSR
 * readable markup helper. The server converts this template to PNG.
 */

export const OG_FOOTER = 'Elix · 閱讀與交流觀點的社群討論區';
const LIMITATION = '內容由使用者發布，驗證標示代表帳號完成的驗證，不代表內容正確。';
const DELIBERATION_LIMITATION = '結果來自主動參與這場討論的帳號，不代表全體民意；兩組樣本重疊，不能相加。';
const KIND_LABELS = { board: '看板', thread: '討論串', content: '貼文', reply: '回覆', deliberation: '審議話題' };
const STAGES = { collecting: '開放回應', frozen: '已凍結', published: '已結案', archived: '已歸檔' };

export function isLegacyOgPath(pathname) {
  const last = String(pathname ?? '').split('/').filter(Boolean).at(-1) ?? '';
  try { return decodeURIComponent(last).endsWith('.svg'); }
  catch { return last.endsWith('.svg'); }
}

export function parseOgImagePath(pathname) {
  const segments = String(pathname ?? '')
    .split('/')
    .filter(Boolean)
    .map((s) => {
      try { return decodeURIComponent(s); }
      catch { return s; }
    });
  if (segments[0] !== 'og') return null;
  const last = segments.at(-1);
  if (!/\.(png|svg)$/.test(last)) return null;
  const id = last.slice(0, -4);
  if (!id) return null;

  if (segments.length === 3 && segments[1] === 'boards') {
    return { kind: 'board', boardId: id };
  }
  if (segments.length === 5 && segments[1] === 'boards' && segments[3] === 'threads') {
    return { kind: 'thread', boardId: segments[2], threadId: id };
  }
  if (segments.length === 3 && segments[1] === 'deliberations') {
    return /^[a-f0-9-]{36}$/.test(id) ? { kind: 'deliberation', id } : null;
  }
  if (segments.length === 5 && segments[1] === 'boards' && segments[3] === 'deliberations') {
    return /^[A-Za-z0-9_-]+$/.test(segments[2]) && /^[a-f0-9-]{36}$/.test(id)
      ? { kind: 'deliberation', boardId: segments[2], id } : null;
  }
  return null;
}

export function buildDynamicOgImageUrl(descriptor, origin, version = null) {
  if (!origin || !descriptor) return null;
  const e = encodeURIComponent;
  let path = null;
  if (descriptor.kind === 'board') {
    path = `/og/boards/${e(descriptor.boardId)}.png`;
  } else if (descriptor.kind === 'thread') {
    path = `/og/boards/${e(descriptor.boardId)}/threads/${e(descriptor.threadId)}.png`;
  } else if (descriptor.kind === 'deliberation') {
    path = descriptor.boardId
      ? `/og/boards/${e(descriptor.boardId)}/deliberations/${e(descriptor.id)}.png`
      : `/og/deliberations/${e(descriptor.id)}.png`;
  } else if (descriptor.kind === 'content') {
    path = `/og/content/${e(descriptor.type)}/${e(descriptor.id)}.png`;
  }
  if (!path) return null;
  let imageOrigin = origin;
  try {
    const url = new URL(origin);
    const host = url.hostname;
    if (url.protocol === 'http:' && host !== 'localhost' && host !== '127.0.0.1' &&
        host !== '[::1]' && !host.endsWith('.localhost')) {
      url.protocol = 'https:';
      imageOrigin = url.origin;
    }
  } catch { return null; }
  return imageOrigin + path + (version ? '?v=' + e(version) : '');
}

const segmenter = new Intl.Segmenter('zh-TW', { granularity: 'grapheme' });

function clean(value) {
  return String(value ?? '')
    .replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F-\u009F\uD800-\uDFFF\uFFFE\uFFFF]/gu, (ch) => {
      // This replacement is applied per code point, so valid supplementary
      // characters do not match; isolated surrogates and controls are removed.
      return /\s/u.test(ch) ? ' ' : '';
    })
    .replace(/\s+/gu, ' ')
    .trim();
}

function units(grapheme) {
  let result = 0;
  for (const ch of grapheme) {
    const cp = ch.codePointAt(0);
    if (/\p{Mark}/u.test(ch) || cp === 0x200d || cp === 0xfe0f) continue;
    if (ch === ' ') result += 0.3;
    else if (cp < 128) {
      if (/[MWmw@%]/.test(ch)) result += 0.92;
      else if (/[A-Z]/.test(ch)) result += 0.76;
      else if (/[0-9]/.test(ch)) result += 0.6;
      else if (/[iljtf.,:;'!|\[\]()]/.test(ch)) result += 0.36;
      else result += 0.6;
    } else result += 1;
  }
  return result;
}

function measure(glyphs) {
  return glyphs.reduce((sum, g) => sum + units(g), 0);
}

function widthOf(text) {
  return measure(Array.from(segmenter.segment(clean(text)), (s) => s.segment));
}

function wrapText(text, max, maxLines) {
  const glyphs = Array.from(segmenter.segment(clean(text)), (s) => s.segment).slice(0, 2000);
  const lines = [];
  let index = 0;
  while (index < glyphs.length && lines.length < maxLines) {
    while (index < glyphs.length && glyphs[index] === ' ') index++;
    if (index >= glyphs.length) break;
    let line = '';
    let used = 0;
    while (index < glyphs.length && used + units(glyphs[index]) <= max) {
      line += glyphs[index];
      used += units(glyphs[index++]);
    }
    if (lines.length === maxLines - 1 && index < glyphs.length) {
      const parts = Array.from(segmenter.segment(line), (s) => s.segment);
      while (parts.length && used + 1 > max) used -= units(parts.pop());
      line = parts.join('').trimEnd() + '…';
      index = glyphs.length;
    }
    lines.push(line.trimEnd());
  }
  return lines;
}

function fitSize(text, size, maxWidth, minimum = 12) {
  const units = widthOf(text);
  if (!units) return size;
  return Math.max(minimum, Math.min(size, Math.floor((maxWidth / units) * 10) / 10));
}

function labelFor({ kind, tierBadge, typeLabel }) {
  if (typeLabel) return clean(typeLabel);
  if (kind && Object.hasOwn(KIND_LABELS, kind)) return KIND_LABELS[kind];
  if (tierBadge && tierBadge !== '真人驗證討論區') return clean(tierBadge);
  return '社群討論區';
}

function suppressed(r) {
  return Boolean(r.suppressed || r.privacy_suppressed || r.privacy_suppression ||
    r.public === false || r.published === false || r.is_public === false);
}

function sampleState(r, label) {
  const unavailable = { state: 'unavailable', text: '暫時無法顯示', alt: label + '暫時無法顯示' };
  if (!r || typeof r !== 'object' || suppressed(r)) return unavailable;
  if (!['ready', 'insufficient'].includes(r.status)) return unavailable;
  const n = r.participant_count;
  const t = r.threshold;
  if (!Number.isSafeInteger(n) || n < 0 || !Number.isSafeInteger(t) || t <= 0) return unavailable;
  if (n < t) {
    const text = `${label} ${n}/${t}`;
    return { state: 'progress', text, alt: `${text}，${label}尚未公開比例` };
  }
  if (r.status === 'insufficient') {
    const text = `已有 ${n} 人回應，目前尚未公開比例`;
    return { state: 'pending', text, alt: `${label} ${text}` };
  }
  return { state: 'ready', n, alt: `${label} ${n} 個帳號` };
}

export function buildDeliberationCard(data) {
  const container = [data.compare, data.comparison, data.cohorts, data.reports]
    .find((v) => v && typeof v === 'object');
  const source = container ?? data;
  let all = source.all ?? source.all_accounts ?? null;
  let verified = source.verified_human ?? source.verified ?? null;
  // Until B7 is available, use only the cohort already present in this response.
  if (!container && !all && !verified) {
    if (data.report?.cohort === 'all_accounts') all = data.report;
    if (data.report?.cohort === 'verified_human') verified = data.report;
  }
  const blocked = [data.report, all, verified].some(
    (r) => r && ['under_review', 'recomputing'].includes(r.status),
  );
  if (blocked) {
    all = { status: 'under_review' };
    verified = { status: 'under_review' };
  }
  const parts = [];
  if (Array.isArray(data.source_urls) && data.source_urls.length) {
    parts.push(`參考報導 ${data.source_urls.length} 篇`);
  }
  if (data.ai_assisted) parts.push('AI 協作，由主持人審定');
  if (!parts.length && data.prompt) parts.push(clean(data.prompt));
  const stage = Object.hasOwn(STAGES, data.status) ? STAGES[data.status] : '';
  return {
    kind: 'deliberation',
    title: clean(data.title) || '大家怎麼看',
    subtitle: parts.join(' · '),
    boardLabel: data.board === 'elix:public' ? '大家怎麼看' : (clean(data.board_title) || '大家怎麼看'),
    typeLabel: stage ? '審議話題 · ' + stage : '審議話題',
    samples: { all, verified },
  };
}

export function buildOgImageAlt(card) {
  const title = clean(card.title ?? 'Elix');
  if (card.kind === 'deliberation') {
    const a = sampleState(card.samples?.all, '全體意見');
    const v = sampleState(card.samples?.verified, '已驗證參與者');
    return `${title}：${a.alt}，${v.alt}。結果不代表全體民意。`;
  }
  return `${labelFor(card)}：${title}。${OG_FOOTER}`;
}

export function renderDynamicOgSvg(card, theme = OG_THEME) {
  const {
    title,
    subtitle = '',
    boardLabel = 'Elix',
    kind,
    samples,
  } = card;
  const c = theme.colors;
  const text = (x, y, value, size, { weight = 400, fill = c.text, end = false } = {}) =>
    `<text x="${x}" y="${y}" font-size="${size}" font-weight="${weight}" fill="${fill}"${end ? ' text-anchor="end"' : ''}> ${escapeHtml(clean(value))}</text>`.replace('> ', '>');

  const badge = labelFor(card);
  const badgeSize = fitSize(badge, 22, 360);
  const badgeWidth = Math.min(380, widthOf(badge) * badgeSize);
  const scopeMax = Math.min(560, Math.max(100, 1120 - 156 - 80 - badgeWidth));
  const scope = wrapText(boardLabel, scopeMax / 22, 1)[0] ?? '';
  const scopeSize = 22;
  const chipWidth = Math.ceil(widthOf(scope) * scopeSize + 40);
  const deliberation = kind === 'deliberation';
  const titleText = clean(title ?? 'Elix') || 'Elix';

  let body = '';
  if (deliberation) {
    const titles = wrapText(titleText, 1040 / 52, 2);
    if (titles.length > 1) {
      const lines = wrapText(titleText, 1040 / 38, 2);
      body += lines.map((line, i) => text(80, 158 + i * 40, line, 34, { weight: 700 })).join('\n  ');
    } else {
      body += text(80, 190, titles[0] ?? 'Elix', 52, { weight: 700 });
    }
    const sub = wrapText(subtitle, 1040 / 26, 1)[0];
    if (sub) body += '\n  ' + text(80, 236, sub, 26, { fill: c.muted });

    for (const [index, key] of ['all', 'verified'].entries()) {
      const x = index === 0 ? 80 : 620;
      const label = index === 0 ? '全體意見' : '已驗證參與者';
      const s = sampleState(samples?.[key], label);
      body += '\n  ' + (index === 0
        ? `<rect x="${x}" y="270" width="500" height="170" rx="16" fill="${c.tile}"/>`
        : `<rect x="${x}" y="270" width="500" height="170" rx="16" fill="${c.surface}" stroke="${c.accent}" stroke-width="2"/>`);
      const tx = x + 32;
      if (s.state === 'progress') {
        body += '\n  ' + text(tx, 350, s.text, fitSize(s.text, 40, 436, 28), { weight: 700 });
        body += '\n  ' + text(tx, 405, '尚未公開比例', 24, { fill: c.muted });
      } else {
        body += '\n  ' + text(tx, 316, label, 26, { weight: 600 });
        if (s.state === 'ready') {
          const count = String(s.n);
          const size = fitSize(count, 60, 436 - 26 * 3.2);
          body += '\n  ' + `<text x="${tx}" y="392" font-size="${size}" font-weight="700" fill="${c.text}">${escapeHtml(count)}<tspan font-size="26" font-weight="500" fill="${c.muted}"> 個帳號</tspan></text>`;
          body += '\n  ' + text(tx, 424,
            index === 0 ? '所有參與這場討論的帳號' : '全體意見中，參與來源另經驗證的帳號',
            20, { fill: c.muted });
        } else {
          body += '\n  ' + text(tx, 374, s.text, fitSize(s.text, 30, 436, 20), { weight: 600, fill: s.state === 'pending' ? c.text : c.muted });
        }
      }
    }
  } else {
    const titles = wrapText(titleText, 1040 / 52, 2);
    body += titles.map((line, i) => text(80, 190 + i * 66, line, 52, { weight: 700 })).join('\n  ');
    const subY = titles.length > 1 ? 314 : 282;
    const subs = wrapText(subtitle, 1040 / 28, 2);
    body += subs.map((line, i) => '\n  ' + text(80, subY + i * 42, line, 28, { fill: c.muted })).join('');
  }

  const limitation = deliberation ? DELIBERATION_LIMITATION : LIMITATION;
  const domain = 'elix.cool';
  return `<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" width="${theme.width}" height="${theme.height}" viewBox="0 0 1200 630" xml:space="preserve" font-family="'${escapeHtml(theme.fontFamily)}', sans-serif">
  <rect width="1200" height="630" fill="${c.background}"/>
  <rect x="40" y="40" width="1120" height="550" rx="20" fill="${c.surface}" stroke="${c.border}" stroke-width="1"/>
  ${text(80, 104, 'Elix', 30, { weight: 700 })}
  ${scope ? `<rect x="156" y="74" width="${chipWidth}" height="40" rx="12" fill="${c.chip}"/>
  ${text(176, 101, scope, scopeSize, { weight: 600, fill: c.accent })}` : ''}
  ${text(1120, 101, badge, badgeSize, { fill: c.muted, end: true })}
  ${body}
  <line x1="80" y1="470" x2="1120" y2="470" stroke="${c.divider}" stroke-width="1"/>
  ${text(80, 508, limitation, fitSize(limitation, 22, 1040, 1), { fill: c.muted })}
  ${text(80, 560, OG_FOOTER, fitSize(OG_FOOTER, 24, 1040 - widthOf(domain) * 22 - 24, 1), { weight: 700 })}
  ${text(1120, 560, domain, 22, { fill: c.muted, end: true })}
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
