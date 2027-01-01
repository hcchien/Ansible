import { renderConsensus } from './src/consensus_view.mjs';

import { createReadStream } from 'node:fs';
import { readFile, stat } from 'node:fs/promises';
import { createServer as createHttpServer, request as httpRequest } from 'node:http';
import { request as httpsRequest } from 'node:https';
import { dirname, extname, resolve, sep } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { createHomeFeedReader, streamHome } from './src/home_ssr.mjs';
import { createHash } from 'node:crypto';
import { existsSync, readdirSync, readFileSync } from 'node:fs';

import {
  buildDescription,
  buildPageMetadata,
  injectMetaTags,
  parseSharePath,
  renderMetaTags,
  resolveOrigin,
} from './src/og_meta.mjs';
import {
  buildDeliberationCard,
  buildDynamicOgImageUrl,
  buildOgImageAlt,
  injectSsrPreview,
  isLegacyOgPath,
  parseOgImagePath,
  renderDynamicOgSvg,
} from './src/og_image.mjs';
import { ogImageVersion, renderOgPng, OgRenderBusyError } from './src/og_png.mjs';
import { renderLegalPage } from './src/legal_pages.mjs';
import { resolveLocale } from './src/web_i18n.mjs';

const discussionPilots = process.env.ELIX_DISCUSSION_PILOTS === 'true' ||
  (process.env.ELIX_DISCUSSION_PILOTS == null && process.env.NODE_ENV !== 'production' && !process.env.K_SERVICE);
const DEFAULT_PORT = 5173;
const DEFAULT_HOST = '127.0.0.1';
const DEFAULT_RELAY_BASE_URL = 'http://localhost:4001';

// Proxy safety limits (finding: unbounded body + no upstream timeout).
// A single client can otherwise stream an unbounded body through the proxy or
// hold a browser request open forever behind a hung relay. Override via env for
// deployments that legitimately need larger uploads / slower upstreams.
const MAX_PROXY_BODY_BYTES = Number(process.env.MAX_PROXY_BODY_BYTES ?? 10 * 1024 * 1024); // 10 MiB
const PROXY_UPSTREAM_TIMEOUT_MS = Number(process.env.PROXY_UPSTREAM_TIMEOUT_MS ?? 30_000);
// The AppView is a separate read service. External/federated content is fetched
// only from it (GET /api/v1/boards/:id/external), so it gets its own upstream.
// Defaults to the relay base URL so single-process dev works out of the box.
const DEFAULT_APPVIEW_BASE_URL = process.env.APPVIEW_URL ?? DEFAULT_RELAY_BASE_URL;
// Requests on these paths are read-only timeline/feed content and route to the AppView
// rather than the relay.
const DRAFT_API_PATH = /^\/api\/v3\/drafts(?:\/|$)/;
const APPVIEW_PROXY_PATH = /^\/api\/v1\/(content\/(?:murmur|note)\/[^/]+|boards\/[^/]+\/external|board-feed|thread\/[^/]+|profiles\/[^/]+|timeline|engagement|home|suggest\/follows|explore|search|search\/actors)$/;
const SERVER_ROOT = dirname(fileURLToPath(import.meta.url));

// Observability baseline (service architecture plan, Phase 0 — closes G17).
// A dependency-free Prometheus counter set: prom-client would be the idiomatic
// choice, but the frontend ships with zero runtime deps, so a tiny hand-rolled
// registry keeps it that way while emitting standard Prometheus exposition.
//
// Exposed series (served at GET /metrics):
//   frontend_requests_total{kind}            — requests by kind (asset/proxy/health/metrics)
//   frontend_upstream_requests_total         — relay calls attempted via the proxy
//   frontend_upstream_errors_total{reason}   — relay calls that failed (transport/5xx)
function createMetrics() {
  const counters = {
    frontend_requests_total: {
      help: 'Frontend HTTP requests by kind.',
      label: 'kind',
      values: new Map(),
    },
    frontend_upstream_requests_total: {
      help: 'Upstream relay calls attempted via the proxy.',
      label: null,
      values: new Map(),
    },
    frontend_upstream_errors_total: {
      help: 'Upstream relay calls that failed, by reason.',
      label: 'reason',
      values: new Map(),
    },
    frontend_web_visitor_views_total: {
      help: 'Aggregate public Web visitor page views by kind (for zero-PII registration funnel ratio).',
      label: 'kind',
      values: new Map(),
    },
  };

  function inc(name, labelValue = '') {
    const counter = counters[name];
    if (!counter) return;
    counter.values.set(labelValue, (counter.values.get(labelValue) ?? 0) + 1);
  }

  function render() {
    let out = '';
    for (const [name, counter] of Object.entries(counters)) {
      out += `# HELP ${name} ${counter.help}\n# TYPE ${name} counter\n`;
      if (counter.values.size === 0) {
        // Emit at zero so the series is discoverable before the first event.
        out += `${name} 0\n`;
        continue;
      }
      for (const key of [...counter.values.keys()].sort()) {
        const value = counter.values.get(key);
        if (counter.label && key !== '') {
          out += `${name}{${counter.label}="${escapeLabel(key)}"} ${value}\n`;
        } else {
          out += `${name} ${value}\n`;
        }
      }
    }
    return out;
  }

  return { inc, render };
}

function escapeLabel(value) {
  return String(value).replace(/\\/g, '\\\\').replace(/"/g, '\\"').replace(/\n/g, '\\n');
}

// Module-level singleton: shared across all servers created in-process.
const metrics = createMetrics();

export { metrics };

const MIME_TYPES = Object.freeze({
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.ttf': 'font/ttf',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.webp': 'image/webp',
  '.ico': 'image/x-icon',
});

// Security headers applied to every response served by this frontend server.
const SECURITY_HEADERS = Object.freeze({
  'x-content-type-options': 'nosniff',
  'x-frame-options': 'DENY',
  'referrer-policy': 'strict-origin-when-cross-origin',
  // Force HTTPS for a year including subdomains. Safe to send unconditionally:
  // browsers ignore HSTS on plain-HTTP responses, so local http dev is unaffected
  // while production (served over TLS) gets strict transport security + preload.
  'strict-transport-security': 'max-age=31536000; includeSubDomains; preload',
  // Deny access to powerful browser features this SPA never uses.
  'permissions-policy': 'geolocation=(), camera=(), microphone=(), payment=(), usb=()',
  // CSP: same-origin scripts plus the required reCAPTCHA script and frame origin.
  // The frontend is a plain ES-module SPA with no inline event handlers or
  // eval usage, so this policy is safe to enforce without nonces.
  'content-security-policy': [
    "default-src 'self'",
    "script-src 'self' https://www.google.com/recaptcha/ https://www.gstatic.com/recaptcha/",
    "frame-src https://www.google.com/recaptcha/ https://recaptcha.google.com/recaptcha/",
    "style-src 'self'",
    "img-src 'self' data:",
    "connect-src 'self' https://www.google.com/recaptcha/",
    "font-src 'self'",
    "object-src 'none'",
    "frame-ancestors 'none'",
    "base-uri 'self'",
    "form-action 'self'",
  ].join('; '),
});

const HOP_BY_HOP_HEADERS = new Set([
  'connection',
  'keep-alive',
  'proxy-authenticate',
  'proxy-authorization',
  'te',
  'trailer',
  'transfer-encoding',
  'upgrade',
]);

// Only production builds have precompressed assets. Never cache API responses,
// localized HTML, runtime configuration or user data in this map.
function loadBundles(root) {
  const bundles = new Map();
  const paths = ['/src/main.mjs', '/src/styles.css'];
  const chunkDir = resolve(root, 'src/chunks');
  if (existsSync(chunkDir)) {
    for (const name of readdirSync(chunkDir)) {
      if (/^[\w-]+\.[a-f0-9]{24}\.mjs$/.test(name)) paths.push('/src/chunks/' + name);
    }
  }
  for (const path of paths) {
    const file = resolve(root, '.' + path);
    if (!existsSync(file + '.br')) continue;
    const identity = readFileSync(file);
    bundles.set(path, {
      identity, br: readFileSync(file + '.br'), gzip: readFileSync(file + '.gz'),
      version: createHash('sha256').update(identity).digest('hex').slice(0, 24),
    });
  }
  return bundles;
}

function selectEncoding(header = '', supported = ['br', 'gzip']) {
  const weights = new Map();
  for (const part of header.toLowerCase().split(',')) {
    const [name, q = '1'] = part.trim().split(/\s*;\s*q\s*=\s*/);
    weights.set(name, Number(q));
  }
  const quality = name => weights.get(name) ?? weights.get('*') ?? 0;
  let best = 'identity';
  let highest = weights.get('identity') ?? 0;
  for (const name of supported) {
    if (quality(name) > highest) {
      highest = quality(name);
      best = name;
    }
  }
  return best;
}

export function createFrontendServer({
  rootDir = SERVER_ROOT,
  relayBaseUrl = process.env.RELAY_BASE_URL ?? DEFAULT_RELAY_BASE_URL,
  publicRelayOrigin = process.env.PUBLIC_RELAY_ORIGIN ?? process.env.RELAY_ORIGIN ?? relayBaseUrl,
  appViewBaseUrl = DEFAULT_APPVIEW_BASE_URL,
  recaptchaSiteKey = process.env.RECAPTCHA_SITE_KEY ?? '',
  appAssociations = appAssociationsFromEnv(),
  logger = console,
} = {}) {
  const resolvedRoot = resolve(rootDir);
  const bundles = loadBundles(resolvedRoot);
  const resolvedRelayBaseUrl = normalizeRelayProxyBaseUrl(relayBaseUrl);
  const resolvedPublicRelayOrigin = normalizePublicOrigin(publicRelayOrigin);
  const resolvedAppViewBaseUrl = normalizeRelayProxyBaseUrl(appViewBaseUrl);
  const readHomeFeed = createHomeFeedReader(resolvedAppViewBaseUrl);

  return createHttpServer((request, response) => {
    handleRequest(request, response, {
      rootDir: resolvedRoot,
      bundles,
      relayBaseUrl: resolvedRelayBaseUrl,
      publicRelayOrigin: resolvedPublicRelayOrigin,
      appViewBaseUrl: resolvedAppViewBaseUrl,
      readHomeFeed,
      discussionPilots,
      recaptchaSiteKey,
      appAssociations,
      logger,
    }).catch((error) => {
      logger?.error?.(error);
      sendJson(response, 500, { error: 'frontend_server_error' });
    });
  });
}

// OS universal-link association config (outbound sharing loop). Same variable
// names as the relay so one deployment env configures both services; each file
// 404s until its identifiers are set (fail-closed — never publish a bogus
// association for an unconfigured host).
function appAssociationsFromEnv() {
  const csv = (value) =>
    String(value ?? '')
      .split(',')
      .map((entry) => entry.trim())
      .filter(Boolean);

  return {
    iosAppIds: csv(process.env.UNIVERSAL_LINK_IOS_APP_IDS),
    androidPackage: (process.env.APP_LINK_ANDROID_PACKAGE ?? '').trim(),
    androidSha256Certs: csv(process.env.APP_LINK_ANDROID_SHA256_CERTS),
  };
}

export function startFrontendServer({
  host = process.env.HOST ?? DEFAULT_HOST,
  port = Number(process.env.PORT ?? DEFAULT_PORT),
  relayBaseUrl = process.env.RELAY_BASE_URL ?? DEFAULT_RELAY_BASE_URL,
  publicRelayOrigin = process.env.PUBLIC_RELAY_ORIGIN ?? process.env.RELAY_ORIGIN ?? relayBaseUrl,
  appViewBaseUrl = DEFAULT_APPVIEW_BASE_URL,
  rootDir = SERVER_ROOT,
  logger = console,
} = {}) {
  const server = createFrontendServer({
    rootDir,
    relayBaseUrl,
    publicRelayOrigin,
    appViewBaseUrl,
    logger,
  });

  return new Promise((resolve, reject) => {
    server.once('error', reject);
    server.listen(port, host, () => {
      server.off('error', reject);
      logger?.log?.(
        `Elix web frontend listening on http://${host}:${server.address().port} -> ${trimTrailingSlash(relayBaseUrl)}`,
      );
      resolve(server);
    });
  });
}

async function handleRequest(request, response, context) {
  const url = new URL(request.url ?? '/', 'http://frontend.local');

  if (url.pathname === '/metrics') {
    // Phase 0 — observability baseline. Deliberately not counted as a request
    // so scrapes do not inflate frontend_requests_total.
    response.writeHead(200, {
      ...SECURITY_HEADERS,
      'content-type': 'text/plain; version=0.0.4; charset=utf-8',
      'cache-control': 'no-store',
    });
    response.end(metrics.render());
    return;
  }

  // Cloud Run reserves some paths ending in z. Keep the old local alias.
  if (url.pathname === '/health' || url.pathname === '/healthz') {
    // Do not include relayBaseUrl in the response — it reveals internal service
    // topology (host, port) to any caller that can reach this endpoint.
    metrics.inc('frontend_requests_total', 'health');
    sendJson(response, 200, {
      ok: true,
      service: 'elix-web-frontend',
    });
    return;
  }

  const bundle = context.bundles.get(url.pathname);
  if (bundle && ['GET', 'HEAD'].includes(request.method)) {
    metrics.inc('frontend_requests_total', 'asset');
    const encoding = selectEncoding(request.headers['accept-encoding']);
    const body = bundle[encoding];
    // A URL from another revision may still reach us during a rollout.
    // Only cache when the actual bytes match the requested version.
    const current = url.pathname.startsWith('/src/chunks/')
      ? url.pathname.endsWith('.' + bundle.version + '.mjs') &&
        (url.search === '' || /^\?retry=[a-z0-9-]+$/.test(url.search))
      : url.search === '?v=' + bundle.version;
    response.writeHead(200, {
      ...SECURITY_HEADERS,
      'content-type': MIME_TYPES[extname(url.pathname)],
      'content-length': body.length,
      'cache-control': current ? 'public, max-age=31536000, immutable' : 'no-store',
      vary: 'Accept-Encoding',
      ...(encoding === 'identity' ? {} : { 'content-encoding': encoding }),
    });
    response.end(request.method === 'HEAD' ? undefined : body);
    return;
  }

  if (url.pathname === '/runtime-config.js') {
    metrics.inc('frontend_requests_total', 'config');
    sendRuntimeConfig(request, response, context.publicRelayOrigin, context.recaptchaSiteKey);
    return;
  }

  // OS universal-link association files. Served before the asset path so the
  // SPA fallback can never shadow them; JSON content-type per both specs.
  if (
    ['/.well-known/apple-app-site-association', '/apple-app-site-association'].includes(
      url.pathname,
    )
  ) {
    metrics.inc('frontend_requests_total', 'association');
    const appIds = context.appAssociations?.iosAppIds ?? [];
    if (appIds.length === 0) {
      sendJson(response, 404, { error: 'universal_links_not_configured' });
      return;
    }
    sendJson(response, 200, {
      webcredentials: { apps: appIds },
      applinks: {
        details: [
          {
            appIDs: appIds,
            components: [{ '/': '/boards/*' }, { '/': '/deliberations' }, { '/': '/deliberations/????????-????-????-????-????????????' }],
            paths: ['/boards/*', '/deliberations', '/deliberations/????????-????-????-????-????????????'],
          },
        ],
      },
    });
    return;
  }

  if (url.pathname === '/.well-known/assetlinks.json') {
    metrics.inc('frontend_requests_total', 'association');
    const { androidPackage = '', androidSha256Certs = [] } = context.appAssociations ?? {};
    if (!androidPackage || androidSha256Certs.length === 0) {
      sendJson(response, 404, { error: 'app_links_not_configured' });
      return;
    }
    sendJson(response, 200, [
      {
        relation: [
          'delegate_permission/common.handle_all_urls',
          'delegate_permission/common.get_login_creds',
        ],
        target: {
          namespace: 'android_app',
          package_name: androidPackage,
          sha256_cert_fingerprints: androidSha256Certs,
        },
      },
    ]);
    return;
  }

  if (url.pathname.startsWith('/api/')) {
    metrics.inc('frontend_requests_total', 'proxy');
    // Curated external, feed, timeline, and search read traffic lives on the AppView;
    // everything else proxies to the relay (where the session cookie lives).
    const upstreamBaseUrl = APPVIEW_PROXY_PATH.test(url.pathname)
      ? context.appViewBaseUrl
      : context.relayBaseUrl;
    await proxyRelayRequest(request, response, url, { relayBaseUrl: upstreamBaseUrl });
    return;
  }

  if (discussionPilots && ['GET','HEAD'].includes(request.method)) {
    const page = await renderConsensus(url, context.relayBaseUrl, { includeShareData: true });
    if (page) {
      let html = page.html;
      if (page.code === 200 && page.shareData) {
        const data = page.shareData;
        const origin = resolveOrigin(request);
        const descriptor = data.board === 'elix:public'
          ? { kind: 'deliberation', id: data.id }
          : { kind: 'deliberation', boardId: String(data.board), id: data.id };
        const card = buildDeliberationCard(data);
        const path = descriptor.boardId
          ? '/boards/' + encodeURIComponent(descriptor.boardId) + '/deliberations/' + encodeURIComponent(data.id)
          : '/deliberations/' + encodeURIComponent(data.id);
        const meta = renderMetaTags({
          type: 'article',
          title: card.title + ' · Elix',
          description: buildDescription(data.prompt) || 'Elix 社群討論平台，歡迎閱讀與參與討論。',
          canonicalUrl: origin ? origin + path : null,
          ...imageMetadata(descriptor, origin, card),
        });
        html = injectMetaTags(html, meta);
      }
      response.writeHead(page.code, {...SECURITY_HEADERS, 'cache-control':'private, no-store',
        'referrer-policy':'no-referrer','content-type':'text/html; charset=utf-8'});
      response.end(request.method==='HEAD' ? undefined : html);
      return;
    }
  }

  // Legal / policy pages (/privacy, /terms, /about, /account-deletion): real
  // path-based documents rendered on the server, because App Store / Play Store
  // reviewers open these URLs directly and never run the SPA. Served before the
  // SPA fallback so the hash router can never shadow them.
  const legalPage = renderLegalPage(url.pathname, {
    locale: url.searchParams.get('lang') ?? request.headers['accept-language'],
  });
  if (legalPage && ['GET', 'HEAD'].includes(request.method ?? 'GET')) {
    metrics.inc('frontend_requests_total', 'legal');
    const body = Buffer.from(legalPage.html, 'utf8');
    response.writeHead(200, {
      ...SECURITY_HEADERS,
      'content-type': 'text/html; charset=utf-8',
      'content-length': body.length,
      'cache-control': 'no-store',
    });
    response.end(request.method === 'HEAD' ? undefined : body);
    return;
  }

  const contentPath = /^\/(og\/)?content\/(thread|comment|post|note|murmur)\/([^/]+)$/.exec(url.pathname);
  if (contentPath && ['GET','HEAD'].includes(request.method)) {
    const [, image, type, raw] = contentPath;
    const id = image ? raw.replace(/\.(png|svg)$/, '') : raw;
    if ((!image || /\.(png|svg)$/.test(raw)) &&
        /^[A-Za-z0-9_:.~-]{1,255}$/.test(id) && id !== '.' && id !== '..') {
      await serveContentLink(request, response, context, type, id, Boolean(image));
      return;
    }
  }

  if (url.pathname === '/og/default.png' && ['GET', 'HEAD'].includes(request.method)) {
    await sendOgPng(request, response, context, renderDynamicOgSvg({ title: 'Elix 社群討論平台，歡迎閱讀與參與討論。' }));
    return;
  }

  // V3 Phase 3 — Dynamic Open Graph PNG preview images for Threads / LINE / PTT.
  const ogImagePath = parseOgImagePath(url.pathname);
  if (ogImagePath && ['GET', 'HEAD'].includes(request.method ?? 'GET')) {
    metrics.inc('frontend_requests_total', 'og_image');
    await serveDynamicOgImage(request, response, ogImagePath, context);
    return;
  }

  // Outbound sharing loop (PM review finding #2): board/thread pages are served
  // with per-page Open Graph + Twitter Card meta tags so a pasted link renders
  // a rich preview in LINE / Threads / Messenger and pulls visitors back in.
  const sharePath = parseSharePath(url.pathname);
  if (sharePath && ['GET', 'HEAD'].includes(request.method ?? 'GET')) {
    metrics.inc('frontend_requests_total', 'share');
    metrics.inc('frontend_web_visitor_views_total', sharePath.kind);
    await serveSharePage(request, response, sharePath, context);
    return;
  }

  // A cross-site navigation can omit Strict cookies. In that case let the
  // normal same-origin bootstrap resolve the session before choosing a feed.
  if (request.method === 'GET' && url.pathname === '/' && !request.headers.authorization &&
      !hasSessionCookie(request.headers.cookie) && request.headers.accept?.includes('text/html') &&
      [undefined, 'none', 'same-origin'].includes(request.headers['sec-fetch-site']) &&
      [...url.searchParams.keys()].every(key => key === 'lang')) {
    const locale = resolveLocale(url.searchParams.get('lang'), null)
      ?? resolveLocale(request.headers['accept-language']);
    const gzip = selectEncoding(request.headers['accept-encoding'], ['gzip']) === 'gzip';
    if (await streamHome(response, context, SECURITY_HEADERS, locale, gzip)) {
      metrics.inc('frontend_requests_total', 'asset');
      return;
    }
  }

  metrics.inc('frontend_requests_total', 'asset');
  await serveFrontendAsset(request, response, url, context);
}

async function publicContent(origin, type, id) {
  try {
    const res = await fetch(new URL(`/api/v3/content/${type}/${encodeURIComponent(id)}`, origin), {
      signal: AbortSignal.timeout(3500), redirect:'error',
    });
    if (!res.ok) return null;
    const {content} = await res.json();
    if (content?.entity_type !== type || content.entity_id !== id || content.visibility !== 'public' ||
        content.sig_verified !== true || content.deleted || content.removed) return null;
    const text = content.payload?.body || content.payload?.content || content.payload?.text;
    return {title: buildDescription(content.payload?.title || text || 'Elix', 72),
      text: typeof text === 'string' ? text : '', boardId: content.board_id};
  } catch { return null; }
}

function imageMetadata(descriptor, origin, card, svg = renderDynamicOgSvg(card)) {
  if (!origin) return {};
  const image = buildDynamicOgImageUrl(descriptor, origin, ogImageVersion(svg));
  return image ? { image, imageAlt: buildOgImageAlt(card) } : {};
}

async function sendOgPng(request, response, context, svg, { revalidate = false } = {}) {
  const url = new URL(request.url ?? '/', 'http://frontend.local');
  const version = ogImageVersion(svg);
  const requested = url.searchParams.get('v');
  if (isLegacyOgPath(url.pathname)) {
    let location = url.pathname;
    if (location.endsWith('.svg')) {
      location = location.slice(0, -4) + '.png';
    } else {
      location = decodeURIComponent(location).split('/').map(encodeURIComponent).join('/');
      location = location.slice(0, -4) + '.png';
    }
    response.writeHead(302, {
      ...SECURITY_HEADERS,
      location: location + '?v=' + version,
      'cache-control': 'no-store',
    });
    response.end();
    return;
  }

  // Public data is re-fetched before this cache is used. The URL hash changes
  // whenever rendered content changes, and short caching limits stale copies.
  const cacheControl = revalidate || (requested !== null && requested !== version)
    ? 'public, no-cache, must-revalidate'
    : 'public, max-age=60, must-revalidate';
  const etag = '"' + version + '"';
  const headers = {
    ...SECURITY_HEADERS,
    'content-type': 'image/png',
    'cache-control': cacheControl,
    etag,
  };
  const matches = String(request.headers['if-none-match'] ?? '')
    .split(',').map((v) => v.trim().replace(/^W\//, ''))
    .some((v) => v === etag || v === '*');
  if (matches) {
    response.writeHead(304, headers);
    response.end();
    return;
  }
  try {
    const body = await renderOgPng(svg);
    response.writeHead(200, { ...headers, 'content-length': body.length });
    response.end(request.method === 'HEAD' ? undefined : body);
  } catch (error) {
    const busy = error instanceof OgRenderBusyError;
    if (!busy) context.logger?.error?.(error);
    response.writeHead(503, {
      ...SECURITY_HEADERS,
      'content-type': 'text/plain; charset=utf-8',
      'cache-control': 'no-store',
      'retry-after': busy ? '2' : '5',
    });
    response.end(request.method === 'HEAD' ? undefined : 'Preview image temporarily unavailable');
  }
}

function contentCard(content, type) {
  return {
    title: content.title,
    subtitle: buildDescription(content.text),
    boardLabel: 'Elix',
    kind: type === 'thread' ? 'thread' : type === 'comment' ? 'reply' : 'content',
  };
}

function boardCard(descriptor, boards, threadPreview) {
  const board = (boards ?? []).find(
    (b) => b?.id === descriptor.boardId || b?.slug === descriptor.boardId,
  );
  const boardTitle = board?.title || descriptor.boardId;
  const title = descriptor.kind === 'thread' && threadPreview?.title ? threadPreview.title : boardTitle;
  const subtitle = descriptor.kind === 'thread'
    ? (threadPreview?.excerpt || board?.description || '')
    : (board?.description || '');
  return { title, subtitle, boardLabel: boardTitle, kind: descriptor.kind };
}

async function serveContentLink(request, response, context, type, id, image) {
  const content = await publicContent(context.relayBaseUrl, type, id);
  const origin = resolveOrigin(request);
  const path = `/content/${type}/${encodeURIComponent(id)}`;
  const headers = {...SECURITY_HEADERS,'cache-control':'private, no-store'};
  let body;
  if (image) {
    if (!content) {response.writeHead(404,headers);response.end();return;}
    await sendOgPng(request, response, context, renderDynamicOgSvg(contentCard(content, type)), { revalidate: true });
    return;
  } else {
    body = (await readFile(resolve(context.rootDir,'index.html'),'utf8')).replace('<head>', '<head><base href="/">');
    if (content) {
      const meta = renderMetaTags({type:'article', title:content.title+' · Elix',
        description:buildDescription(content.text), canonicalUrl:origin ? origin+path : null, ...imageMetadata({kind:'content', type, id}, origin, contentCard(content, type))});
      body = injectSsrPreview(injectMetaTags(body,meta),{...content,description:content.text});
    }
    body = localizeHtmlDocument(body,request);
    headers['content-type']='text/html; charset=utf-8';
  }
  response.writeHead(200, headers);
  response.end(request.method==='HEAD'?undefined:body);
}

// Serves the SPA index.html with per-page OG/Twitter meta injected into the
// <head>. Board metadata is sourced from the relay's public boards list; a
// relay failure degrades gracefully to origin-only canonical tags rather than
// taking the page down (the SPA still boots for human visitors regardless).
async function serveSharePage(request, response, sharePath, context) {
  const { rootDir, relayBaseUrl } = context;
  let html;
  try {
    html = await readFile(resolve(rootDir, 'index.html'), 'utf8');
  } catch {
    // No index.html to enrich — fall back to the normal asset/SPA path.
    await serveFrontendAsset(request, response, new URL(request.url ?? '/', 'http://frontend.local'), context);
    return;
  }

  html = html.replace('<head>', '<head><base href="/">');
  const origin = resolveOrigin(request);
  const [boards, threadPreview, full] = await Promise.all([
    fetchPublicBoards(relayBaseUrl),
    sharePath.kind === 'thread'
      ? fetchThreadPreview(relayBaseUrl, sharePath.threadId)
      : Promise.resolve(null),
    sharePath.kind === 'thread' ? publicContent(relayBaseUrl,'thread',sharePath.threadId) : null,
  ]);
  const metadata = buildPageMetadata(sharePath, { boards, origin, threadPreview });
  const enrichedMetadata = {
    ...metadata,
    ...imageMetadata(sharePath, origin, boardCard(sharePath, boards, threadPreview)),
  };
  const headTags = renderMetaTags(enrichedMetadata);
  const document = injectSsrPreview(injectMetaTags(html, headTags), {
    title: enrichedMetadata.title,
    description: full?.text || enrichedMetadata.description,
    boardId: sharePath.boardId,
  });
  const body = Buffer.from(localizeHtmlDocument(document, request), 'utf8');

  response.writeHead(200, {
    ...SECURITY_HEADERS,
    'content-type': 'text/html; charset=utf-8',
    'content-length': body.length,
    'cache-control': 'no-store',
  });
  response.end(request.method === 'HEAD' ? undefined : body);
}

function publicDeliberation(data, id) {
  if (!data || typeof data !== 'object' || data.id !== id) return false;
  if (data.deleted || data.removed || data.status === 'draft') return false;
  if (data.visibility && data.visibility !== 'public') return false;
  return data.is_public !== false;
}

async function serveDynamicOgImage(request, response, descriptor, context) {
  const { relayBaseUrl } = context;
  let card;
  if (descriptor.kind === 'deliberation') {
    const headers = { ...SECURITY_HEADERS, 'cache-control': 'private, no-store' };
    if (!context.discussionPilots) {
      response.writeHead(404, headers);
      response.end();
      return;
    }
    const api = descriptor.boardId
      ? '/api/v3/boards/' + encodeURIComponent(descriptor.boardId) + '/deliberations/' + encodeURIComponent(descriptor.id)
      : '/api/v3/public-deliberations/' + encodeURIComponent(descriptor.id);
    try {
      const res = await fetch(new URL(api, relayBaseUrl), {
        signal: AbortSignal.timeout(5000), redirect: 'error',
      });
      if (!res.ok) {
        await res.body?.cancel();
        response.writeHead(res.status >= 500 || res.status === 429 ? 503 : 404, headers);
        response.end();
        return;
      }
      const data = await res.json();
      if (!publicDeliberation(data, descriptor.id)) {
        response.writeHead(404, headers);
        response.end();
        return;
      }
      card = buildDeliberationCard(data);
    } catch {
      response.writeHead(503, { ...headers, 'retry-after': '5' });
      response.end();
      return;
    }
  } else {
    const [boards, threadPreview] = await Promise.all([
      fetchPublicBoards(relayBaseUrl),
      descriptor.kind === 'thread'
        ? fetchThreadPreview(relayBaseUrl, descriptor.threadId)
        : Promise.resolve(null),
    ]);
    card = boardCard(descriptor, boards, threadPreview);
  }
  await sendOgPng(request, response, context, renderDynamicOgSvg(card), {
    revalidate: descriptor.kind === 'deliberation',
  });
}

// Fetches the relay's public boards list (same endpoint the SPA uses) for
// board title/description. Uses node http/https directly (the frontend ships
// with zero runtime deps and targets Node < 18, where global fetch is absent),
// returning [] on any failure so meta injection never blocks page delivery.
function fetchPublicBoards(relayBaseUrl) {
  return new Promise((resolvePromise) => {
    let settled = false;
    const finish = (value) => {
      if (settled) return;
      settled = true;
      resolvePromise(value);
    };

    let relayUrl;
    try {
      relayUrl = new URL('/api/v1/forum-host/boards', `${trimTrailingSlash(relayBaseUrl)}/`);
    } catch {
      finish([]);
      return;
    }

    const requestFn = relayUrl.protocol === 'https:' ? httpsRequest : httpRequest;
    const relayRequest = requestFn(
      relayUrl,
      { method: 'GET', headers: { accept: 'application/json' } },
      (relayResponse) => {
        if ((relayResponse.statusCode ?? 500) >= 400) {
          relayResponse.resume();
          finish([]);
          return;
        }
        let raw = '';
        relayResponse.setEncoding('utf8');
        relayResponse.on('data', (chunk) => {
          raw += chunk;
        });
        relayResponse.on('end', () => {
          try {
            const payload = JSON.parse(raw);
            finish(
              (payload?.boards ?? []).map((board) => ({
                id: board?.hosted_board_id ?? '',
                slug: board?.slug ?? board?.hosted_board_id ?? '',
                title: board?.title ?? '',
                description: board?.description ?? '',
              })),
            );
          } catch {
            finish([]);
          }
        });
      },
    );

    relayRequest.on('error', () => finish([]));
    relayRequest.setTimeout(2000, () => {
      relayRequest.destroy();
      finish([]);
    });
    relayRequest.end();
  });
}

// Fetches the relay's per-thread preview (title + first-reply excerpt) for a
// shared thread link. Same degrade-to-null discipline as fetchPublicBoards:
// any failure (404 removed/unknown thread, timeout, bad JSON) yields null and
// the OG injector falls back to board-level metadata.
function fetchThreadPreview(relayBaseUrl, threadId) {
  return new Promise((resolvePromise) => {
    let settled = false;
    const finish = (value) => {
      if (settled) return;
      settled = true;
      resolvePromise(value);
    };

    let relayUrl;
    try {
      relayUrl = new URL(
        `/api/v1/forum-host/threads/${encodeURIComponent(threadId)}/preview`,
        `${trimTrailingSlash(relayBaseUrl)}/`,
      );
    } catch {
      finish(null);
      return;
    }

    const requestFn = relayUrl.protocol === 'https:' ? httpsRequest : httpRequest;
    const relayRequest = requestFn(
      relayUrl,
      { method: 'GET', headers: { accept: 'application/json' } },
      (relayResponse) => {
        if ((relayResponse.statusCode ?? 500) >= 400) {
          relayResponse.resume();
          finish(null);
          return;
        }
        let raw = '';
        relayResponse.setEncoding('utf8');
        relayResponse.on('data', (chunk) => {
          raw += chunk;
        });
        relayResponse.on('end', () => {
          try {
            const payload = JSON.parse(raw);
            finish(payload && typeof payload === 'object' ? payload : null);
          } catch {
            finish(null);
          }
        });
      },
    );

    relayRequest.on('error', () => finish(null));
    relayRequest.setTimeout(2000, () => {
      relayRequest.destroy();
      finish(null);
    });
    relayRequest.end();
  });
}

async function serveFrontendAsset(request, response, url, { rootDir }) {
  if (!['GET', 'HEAD'].includes(request.method ?? 'GET')) {
    response.writeHead(405, { ...SECURITY_HEADERS, allow: 'GET, HEAD' });
    response.end();
    return;
  }

  const pathname = safeDecodePath(url.pathname);
  if (pathname === '/oauth/native' || pathname === '/oauth/callback') {
    const html = '<!doctype html><html lang="en"><head><meta charset="utf-8"><base href="/"><meta name="viewport" content="width=device-width, initial-scale=1"><meta name="referrer" content="no-referrer"><title>Elix verification</title><link rel="stylesheet" href="/src/styles.css"></head><body><main id="forum-root" class="settings-home">正在開啟驗證 / Opening verification…</main><script type="module" src="/src/oauth_handoff_bootstrap.mjs"></script></body></html>';
    response.writeHead(200, { ...SECURITY_HEADERS, 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store', 'referrer-policy': 'no-referrer' });
    response.end(request.method === 'HEAD' ? undefined : html);
    return;
  }
  const requestedPath = pathname === '/' ? '/index.html' : pathname;
  const filePath = resolve(rootDir, `.${requestedPath}`);
  const relativePath = filePath.slice(resolve(rootDir).length).split(sep).join('/').toLowerCase();
  if (relativePath === '/og-assets' || relativePath.startsWith('/og-assets/') ||
      relativePath === '/node_modules' || relativePath.startsWith('/node_modules/') ||
      /^\/src\/og_png(?:_worker)?\.mjs(?:\.|$)/.test(relativePath)) {
    response.writeHead(404, { ...SECURITY_HEADERS, 'content-type': 'text/plain; charset=utf-8', 'cache-control': 'no-store' });
    response.end('Not found');
    return;
  }

  if (!isPathInside(filePath, rootDir)) {
    response.writeHead(403, { ...SECURITY_HEADERS, 'content-type': 'text/plain; charset=utf-8' });
    response.end('Forbidden');
    return;
  }

  const resolvedFilePath = await resolveStaticFile(filePath, rootDir, pathname);
  if (!resolvedFilePath) {
    response.writeHead(404, { ...SECURITY_HEADERS, 'content-type': 'text/plain; charset=utf-8',
      ...(pathname.startsWith('/src/chunks/') ? { 'cache-control': 'no-store' } : {}) });
    response.end('Not found');
    return;
  }

  if (resolvedFilePath === resolve(rootDir, 'index.html')) {
    let html = localizeHtmlDocument(await readFile(resolvedFilePath, 'utf8'), request);
    // OAuth returns to a nested path. Resolve the bootstrap assets at the root
    // so the callback can load, remove its one-time code and restore the session.
    if (pathname === '/oauth/callback') html = html.replace('<head>', '<head>\n    <base href="/" />');
    const body = Buffer.from(html);
    response.writeHead(200, {
      ...SECURITY_HEADERS,
      'content-type': 'text/html; charset=utf-8',
      'content-length': body.length,
      'cache-control': 'no-store',
      ...(pathname === '/oauth/callback' ? { 'referrer-policy': 'no-referrer' } : {}),
      vary: 'Accept-Language',
    });
    response.end(request.method === 'HEAD' ? undefined : body);
    return;
  }
  await streamFile(response, resolvedFilePath, request.method === 'HEAD');
}

function localizeHtmlDocument(html, request) {
  const url = new URL(request.url, 'http://localhost');
  const locale = resolveLocale(url.searchParams.get('lang'), null)
    ?? resolveLocale(request.headers['accept-language']);
  return html.replace(/<html\b[^>]*>/i, (tag) => /\blang=["'][^"']*["']/i.test(tag)
    ? tag.replace(/\blang=["'][^"']*["']/i, `lang="${locale}"`)
    : tag.replace(/>$/, ` lang="${locale}">`));
}

async function resolveStaticFile(filePath, rootDir, pathname) {
  try {
    const fileStat = await stat(filePath);
    if (fileStat.isFile()) return filePath;
  } catch {
    // Fall through to SPA fallback.
  }

  if (!extname(pathname)) {
    return resolve(rootDir, 'index.html');
  }

  return null;
}

async function streamFile(response, filePath, headOnly) {
  const fileStat = await stat(filePath);
  response.writeHead(200, {
    ...SECURITY_HEADERS,
    'content-type': MIME_TYPES[extname(filePath)] ?? 'application/octet-stream',
    'content-length': fileStat.size,
    'cache-control': 'no-store',
  });

  if (headOnly) {
    response.end();
    return;
  }

  await new Promise((resolvePromise, reject) => {
    createReadStream(filePath)
      .once('error', reject)
      .once('end', resolvePromise)
      .pipe(response);
  });
}

function proxyRelayRequest(clientRequest, clientResponse, url, { relayBaseUrl }) {
  return new Promise((resolvePromise) => {
    const upstreamStartedAt = performance.now();
    const relayUrl = new URL(`${url.pathname}${url.search}`, relayBaseUrl);
    const requestFn = relayUrl.protocol === 'https:' ? httpsRequest : httpRequest;
    const headers = filterProxyHeaders(clientRequest.headers);
    headers.host = relayUrl.host;

    // Reject oversized bodies up front when the client advertises a length,
    // before opening an upstream connection at all.
    const declaredLength = Number(clientRequest.headers['content-length']);
    if (Number.isFinite(declaredLength) && declaredLength > MAX_PROXY_BODY_BYTES) {
      sendJson(clientResponse, 413, { error: 'payload_too_large' });
      // Drain and discard so the socket can be reused / closed cleanly.
      clientRequest.resume();
      resolvePromise();
      return;
    }

    metrics.inc('frontend_upstream_requests_total');

    let settled = false;
    const finishOnce = () => {
      if (settled) return;
      settled = true;
      resolvePromise();
    };

    const relayRequest = requestFn(
      relayUrl,
      {
        method: clientRequest.method,
        headers,
      },
      (relayResponse) => {
        const status = relayResponse.statusCode ?? 502;
        if (status >= 500) {
          metrics.inc('frontend_upstream_errors_total', 'upstream_5xx');
        }
        // Merge security headers last so they cannot be overridden by relay.
        // Draft endpoints must never be cached by browsers, proxies, or CDNs,
        // and request/response bodies are never logged. Strong ETag, Retry-After,
        // Idempotency-Replayed, Origin, If-Match, Idempotency-Key, and
        // x-ansible-protocol pass through filterProxyHeaders untouched.
        const proxiedHeaders = {
          ...filterProxyHeaders(relayResponse.headers),
          ...SECURITY_HEADERS,
          ...(DRAFT_API_PATH.test(url.pathname) ? { 'cache-control': 'private, no-store' } : {}),
          'server-timing': `upstream;dur=${(performance.now() - upstreamStartedAt).toFixed(1)}`,
        };
        clientResponse.writeHead(status, proxiedHeaders);
        relayResponse.pipe(clientResponse);
        relayResponse.on('end', finishOnce);
        relayResponse.on('error', (error) => {
          if (!clientResponse.destroyed) clientResponse.destroy(error);
          finishOnce();
        });
      },
    );

    // A timed-out browser request must not keep a slow upstream request and
    // socket alive after navigation. Normal completed responses are untouched.
    clientResponse.on('close', () => {
      if (!clientResponse.writableFinished) relayRequest.destroy();
      finishOnce();
    });

    // Cap how long we wait on a hung/slow relay so the browser request can't be
    // held open forever. Applies to connect + response latency on this socket.
    relayRequest.setTimeout(PROXY_UPSTREAM_TIMEOUT_MS, () => {
      metrics.inc('frontend_upstream_errors_total', 'timeout');
      relayRequest.destroy(new Error('upstream_timeout'));
    });

    relayRequest.on('error', (error) => {
      if (clientResponse.destroyed) {
        finishOnce();
        return;
      }
      metrics.inc('frontend_upstream_errors_total', 'transport');
      // Headers may already be sent if the relay started responding; only write
      // a synthetic error status when nothing has been flushed yet.
      if (!clientResponse.headersSent) {
        const isTimeout = error?.message === 'upstream_timeout';
        sendJson(clientResponse, isTimeout ? 504 : 502, {
          error: isTimeout ? 'relay_timeout' : 'relay_unavailable',
        });
      } else {
        clientResponse.destroy();
      }
      finishOnce();
    });

    // Enforce the body cap even when the client lies about (or omits)
    // content-length: count streamed bytes and abort if the ceiling is crossed.
    let streamedBytes = 0;
    clientRequest.on('data', (chunk) => {
      streamedBytes += chunk.length;
      if (streamedBytes > MAX_PROXY_BODY_BYTES) {
        metrics.inc('frontend_upstream_errors_total', 'body_too_large');
        clientRequest.unpipe(relayRequest);
        relayRequest.destroy(new Error('payload_too_large'));
        if (!clientResponse.headersSent) {
          sendJson(clientResponse, 413, { error: 'payload_too_large' });
        }
        finishOnce();
      }
    });

    clientRequest.pipe(relayRequest);
  });
}

function filterProxyHeaders(headers) {
  return Object.fromEntries(
    Object.entries(headers).filter(([name]) => !HOP_BY_HOP_HEADERS.has(name.toLowerCase())),
  );
}

function sendJson(response, status, body) {
  const json = JSON.stringify(body);
  response.writeHead(status, {
    ...SECURITY_HEADERS,
    'content-type': 'application/json; charset=utf-8',
    'content-length': Buffer.byteLength(json),
    'cache-control': 'no-store',
  });
  response.end(json);
}

function hasSessionCookie(cookie = '') {
  return cookie.split(';').some(pair => /^(elix_session|trisaura_session)=/.test(pair.trim()));
}

// Both Relay session cookies are HttpOnly and scoped to /. This is only a
// negative hint for the initial public home read, never proof of a session.
// Without same-origin browser request metadata keep the full V3-first lookup.
function initialSessionLookup({ headers }) {
  if (headers['sec-fetch-site'] !== 'same-origin' || headers['sec-fetch-dest'] !== 'script'
      || headers.authorization) return undefined;
  const names = (headers.cookie ?? '').split(';').map(pair => pair.trim().split('=', 1)[0]);
  if (names.includes('elix_session')) return undefined;
  return names.includes('trisaura_session') ? 'legacy' : 'guest';
}

function sendRuntimeConfig(request, response, relayOrigin, recaptchaSiteKey) {
  const config = {
    initialSessionLookup: initialSessionLookup(request),
    relayOrigin,
    recaptchaSiteKey: String(recaptchaSiteKey ?? '').trim(),
    discussionPilots,
    notificationPollIntervalMs: Number(process.env.NOTIFICATION_POLL_INTERVAL_MS ?? 300000),
  };
  const body =
    `globalThis.__ELIX_RUNTIME_CONFIG__ = Object.freeze(${JSON.stringify(config)});\n` +
    `if (globalThis.location?.hash && location.hash !== '#/') document.documentElement.classList.add('skip-home-preview');\n`;
  response.writeHead(200, {
    ...SECURITY_HEADERS,
    'content-type': 'text/javascript; charset=utf-8',
    'content-length': Buffer.byteLength(body),
    'cross-origin-resource-policy': 'same-origin',
    'cache-control': 'no-store',
  });
  response.end(body);
}

function safeDecodePath(pathname) {
  try {
    return decodeURIComponent(pathname);
  } catch {
    return '/';
  }
}

function isPathInside(filePath, rootDir) {
  const normalizedRoot = rootDir.endsWith(sep) ? rootDir : `${rootDir}${sep}`;
  return filePath === rootDir || filePath.startsWith(normalizedRoot);
}

function trimTrailingSlash(value) {
  return String(value).replace(/\/+$/, '');
}

function normalizeRelayProxyBaseUrl(value) {
  try {
    const url = new URL(value);
    if (url.protocol === 'http:' && url.hostname === 'localhost' && url.port === '4001') {
      url.hostname = '127.0.0.1';
    }
    return trimTrailingSlash(url.toString());
  } catch {
    return trimTrailingSlash(value);
  }
}

function normalizePublicOrigin(value) {
  try {
    const url = new URL(value);
    return url.origin;
  } catch {
    return String(value ?? '').replace(/\/+$/, '');
  }
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  startFrontendServer();
}
