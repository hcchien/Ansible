# ansible_distribution_frontend — Public Forum Web Frontend

A Node ES-module SPA (`server.mjs` + `src/`) that renders the
public Forum Host views and the app-approved DID web-session flow. The browser
talks only to this origin; the server proxies `/api/*` to the relay, which keeps
the `SameSite=Strict` web-session cookie working.

## Prerequisites

- Node ≥ 22 (esbuild for production builds; @resvg/resvg-wasm for server-side Open Graph PNG rendering)
- A reachable relay for `/api/*` (`RELAY_BASE_URL`)

## Local development

```bash
cd ansible_distribution_frontend
npm run dev                # node server.mjs — listens on :5173, proxies /api/* to RELAY_BASE_URL
```

### Tests

```bash
npm ci
npm test                   # runs test/*.test.mjs
```

### Production assets and performance checks

```bash
npm ci
npm run build
node test-build.mjs
node dist/server.mjs
```

The Docker build runs the same asset checks. Only version-matched JS and CSS
are cached long term. HTML, runtime configuration and API requests stay dynamic.
The server selects prebuilt Brotli or gzip responses when supported.

For a local guest-feed benchmark, stop the dev server, install Chrome and make
`playwright-core` available (locally or via `NODE_PATH`). Run `node benchmark.mjs`
after building. It compares source and production on port 5173 using a local
fixture, 80 ms latency and 4 Mbps download. Each result is the middle of five
visits sorted by time to the first visible post. Repeat visits reuse the same
browser cache. These measurements exclude real backend execution and cold starts.

### Public home SSR

For anonymous HTML visits to `/`, the Web service streams the shell and scripts
while requesting the first public Explore page from `APPVIEW_URL`. V3 points
this origin at the Core read API. Only verified public items can enter the HTML.
The server renders up to three cards and sends the same first page as escaped
JSON for the initial default route. Metadata and engagement still load separately.
The first guest page uses 10 items and the next cursor requests up to 50.
After 450 ms the server streams the loading shell and waits for the same read.
At two seconds the client shows a retry button. Oversized or ineligible pages
are never embedded in HTML. Authenticated requests bypass SSR. Fragment routes cannot be seen
by the server, so the browser hides and discards the preview for other routes.

The browser benchmark measures the first visible post separately from the
client render and checks that each default visit made just one upstream Explore
read. Concurrent default anonymous visits on one frontend instance share the
in-flight first-page read, but each visit renders its own language and the
result is not cached. Session-bearing requests and other feeds are excluded.

Run `node benchmark-home-burst.mjs BASELINE_DIR CANDIDATE_DIR` to compare two
frontend trees with a local, queue-limited upstream. It reports the median of
five burst p95s (time to the full HTML response) and upstream reads per burst.
The fixture models shared upstream contention, not production latency or
single-visitor speed.

## Open Graph images

The server renders 1200×630 PNG share images with WebAssembly and bundled Noto
Sans TC fonts. Visual tokens live in src/og_theme.mjs; the SVG template is in
src/og_image.mjs. src/og_png.mjs caches images and limits rendering work.
Fonts and the renderer ship in the production image and are not sent to browsers.
See og-assets/README.md for licenses.

OG_DEFAULT_IMAGE, when set, must be a 1200×630 PNG. Legacy SVG default URLs
are replaced with the generated /og/default.png.

## Health check

Use `GET /health` for the Web service. Expect HTTP 200 and the JSON object
`{"ok":true,"service":"elix-web-frontend"}`. This checks the Web process without
querying Core or rendering the feed. Cloud Run can intercept `/healthz`, so use
that alias only for local compatibility.

## Environment variables

| Var | Purpose | Default |
|---|---|---|
| `RELAY_BASE_URL` | Relay the server proxies `/api/*` to | `http://localhost:4001` |
| `PUBLIC_RELAY_ORIGIN` | Public relay origin embedded in app-login QR payloads | `RELAY_BASE_URL` |
| `APPVIEW_URL` | AppView the server proxies curated external content (`GET /api/v1/boards/:id/external`) to | `RELAY_BASE_URL` |
| `HOST` | Bind address | `127.0.0.1` (image: `0.0.0.0`) |
| `PORT` | HTTP port | `5173` (image: `8080`) |

Point `RELAY_BASE_URL` at the deployed relay in production, and add this
frontend's origin to the relay's `WEB_ALLOWED_ORIGINS`.
Set `PUBLIC_RELAY_ORIGIN` when the proxy upstream is not the same public origin
that the Elix app should call from scanned login QR codes.

`APPVIEW_URL` is a separate read service for curated, never-verified federated
("站外 / fediverse") content. Only `GET /api/v1/boards/:id/external` is routed
there; all other `/api/*` traffic still goes to the relay. It defaults to
`RELAY_BASE_URL` so single-process dev works without extra config; set it
explicitly once the AppView is a distinct origin. An AppView outage degrades
gracefully — the board page still renders, the external section just shows an
empty/unavailable state.

## Metrics

Prometheus metrics are exposed at `GET /metrics` (plain text). The registry is a
tiny dependency-free counter set in `server.mjs` (no `prom-client`, keeping the
frontend zero-runtime-dep); the `/metrics` scrape is not self-counted. Series:

| Metric | Type | Labels | Source |
|---|---|---|---|
| `frontend_requests_total` | counter | `kind` (`asset`/`proxy`/`health`) | every served request |
| `frontend_upstream_requests_total` | counter | — | relay calls attempted via the `/api/*` proxy |
| `frontend_upstream_errors_total` | counter | `reason` (`transport`/`upstream_5xx`) | failed relay calls |

## Docker

```bash
docker build -t ansible-web ansible_distribution_frontend
docker run -p 8080:8080 -e RELAY_BASE_URL=https://relay.elix.cool ansible-web
```

## Deploy

Cloud Run runbook: [`../docs/deployment/cloud_run_deploy.md`](../docs/deployment/cloud_run_deploy.md) (§8 Frontend).

### Signed-in Feed and board first-page benchmark

From this directory, run `node benchmark-feed-first-page.mjs BASELINE_WEB_DIR .`
against a clean copy of the baseline frontend. It compares identical fixture
responses through the real Web route controller and renderer: first-page row
count, JSON bytes before/after gzip, and fixture p95 route-to-HTML time.
The 10-row first page keeps the normal authenticated Home read and the
existing public board read (including its server-side visibility checks).
Cursor links expose older results in batches of up to 50. This benchmark does
not measure production database, network, or browser paint time.
