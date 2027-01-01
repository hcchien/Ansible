import { build } from 'esbuild';
import { createHash } from 'node:crypto';
import { cp, mkdir, readFile, rm, writeFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { basename, dirname, join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { brotliCompressSync, gzipSync } from 'node:zlib';

await mkdir('dist', { recursive: true });
await cp('src', 'dist/src', { recursive: true });
await cp('assets', 'dist/assets', { recursive: true });
// Server-only renderer and fonts; never included in the browser bundle.
await rm('dist/og-assets', { recursive: true, force: true });
await cp('og-assets', 'dist/og-assets', { recursive: true });
const require = createRequire(import.meta.url);
const resvgDir = dirname(require.resolve('@resvg/resvg-wasm/index_bg.wasm'));
await mkdir('dist/og-assets/resvg', { recursive: true });
for (const name of ['index.mjs', 'index_bg.wasm']) {
  await cp(join(resvgDir, name), join('dist/og-assets/resvg', name));
}
await cp('server.mjs', 'dist/server.mjs');

const common = {
  bundle: true, minify: true, external: ['/assets/*'],
  target: ['es2022', 'safari16'], charset: 'utf8', write: false,
};
const hash = bytes => createHash('sha256').update(bytes).digest('hex').slice(0, 24);
async function save(file, bytes) {
  await writeFile(file, bytes);
  await writeFile(file + '.br', brotliCompressSync(bytes));
  await writeFile(file + '.gz', gzipSync(bytes, { level: 9 }));
}

// Keep shared state (especially the current locale) in the initial bundle.
// The lazy chunk receives only the bindings it uses when initialized.
const sharedModules = new Set([
  'forum_shell_renderer.mjs', 'forum_ui_text.mjs', 'web_i18n.mjs',
  'error_taxonomy.mjs', 'relay_api_client.mjs',
]);
const srcDir = resolve('src');
const shared = new Map();

const lazy = await build({
  ...common,
  entryPoints: ['src/report_dialog.mjs'],
  format: 'cjs',
  plugins: [{
    name: 'share-initial-modules',
    setup(b) {
      b.onResolve({ filter: /^\./ }, args => {
        const file = resolve(args.resolveDir, args.path);
        const name = basename(file);
        if (dirname(file) === srcDir && sharedModules.has(name)) {
          return { path: name, namespace: 'elix-shared', sideEffects: false };
        }
      });
      b.onLoad({ filter: /.*/, namespace: 'elix-shared' }, async args => {
        const mod = await import(pathToFileURL(resolve(srcDir, args.path)).href);
        const contents = Object.keys(mod).map(key =>
          'export const ' + key + ' = /* @__PURE__ */ __elixShared(' + JSON.stringify(args.path) + ', ' + JSON.stringify(key) + ');'
        ).join('\n');
        return { contents, loader: 'js' };
      });
    },
  }],
});

// Record the bindings that survived tree shaking in the lazy chunk.
let lazyCode = lazy.outputFiles[0].text;
lazyCode = lazyCode.replace(/__elixShared\((["'])([^"']+)\1,\s*(["'])([^"']+)\3\)/g, (_, q1, name, q2, key) => {
  if (!shared.has(name)) shared.set(name, new Set());
  shared.get(name).add(key);
  return '__elixShared[' + JSON.stringify(name) + '][' + JSON.stringify(key) + ']';
});
if (lazyCode.includes('__elixShared(')) throw new Error('Unresolved shared binding in lazy chunk');

const chunk = Buffer.from(
  'export default function initialize(__elixShared) {\n' +
  'const module = { exports: {} };\n' +
  'const exports = module.exports;\n' +
  lazyCode + '\n' +
  'return module.exports;\n' +
  '}\n'
);
const chunkName = 'report-dialog.' + hash(chunk) + '.mjs';
const chunkUrl = '/src/chunks/' + chunkName;
await rm('dist/src/chunks', { recursive: true, force: true });
await mkdir('dist/src/chunks', { recursive: true });
await save('dist' + chunkUrl, chunk);

const imports = [];
const objects = [];
let index = 0;
for (const [name, keys] of shared) {
  const fields = [];
  const specifiers = [];
  for (const key of keys) {
    const local = 'shared' + index++;
    specifiers.push(key + ' as ' + local);
    fields.push(JSON.stringify(key) + ': ' + local);
  }
  imports.push('import { ' + specifiers.join(', ') + ' } from ' + JSON.stringify('./' + name) + ';');
  objects.push(JSON.stringify(name) + ': { ' + fields.join(', ') + ' }');
}
const loader = imports.join('\n') + '\n' +
  'let initialized;\n' +
  'export async function loadReportDialog(attempt = 0) {\n' +
  '  if (initialized) return initialized;\n' +
  '  const base = ' + JSON.stringify(chunkUrl) + ';\n' +
  // Browsers can retain failed module fetches; a retry needs a fresh URL.
  '  const url = attempt ? base + "?retry=" + Date.now().toString(36) + "-" + attempt : base;\n' +
  '  const loaded = await import(url);\n' +
  '  initialized ??= loaded.default({ ' + objects.join(', ') + ' });\n' +
  '  return initialized;\n' +
  '}\n';

const loaderPlugin = {
  name: 'production-report-loader',
  setup(b) {
    b.onLoad({ filter: /report_dialog_chunk\.mjs$/ }, args => {
      if (args.path === resolve(srcDir, 'report_dialog_chunk.mjs')) {
        return { contents: loader, loader: 'js', resolveDir: srcDir };
      }
    });
  },
};

let html = await readFile('index.html', 'utf8');
for (const entry of ['main.mjs', 'styles.css']) {
  const { outputFiles: [file] } = await build({
    ...common, entryPoints: ['src/' + entry], format: 'esm', outfile: 'dist/src/' + entry,
    plugins: entry === 'main.mjs' ? [loaderPlugin] : [],
  });
  const bytes = file.contents;
  const version = hash(bytes);
  await save(file.path, bytes);
  html = html.replace('./src/' + entry, '/src/' + entry + '?v=' + version);
}
await writeFile('dist/index.html', html.replace('./runtime-config.js', '/runtime-config.js'));
