import { build } from 'esbuild';
import { createHash } from 'node:crypto';
import { cp, mkdir, readFile, writeFile, rm } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { dirname, join } from 'node:path';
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
let html = await readFile('index.html', 'utf8');
for (const entry of ['main.mjs', 'styles.css']) {
  const { outputFiles: [file] } = await build({
    entryPoints: ['src/' + entry], bundle: true, format: 'esm', minify: true,
    external: ['/assets/*'], target: ['es2022', 'safari16'], charset: 'utf8', write: false, outfile: 'dist/src/' + entry,
  });
  const bytes = file.contents;
  const version = createHash('sha256').update(bytes).digest('hex').slice(0, 24);
  await writeFile(file.path, bytes);
  await writeFile(file.path + '.br', brotliCompressSync(bytes));
  await writeFile(file.path + '.gz', gzipSync(bytes, { level: 9 }));
  html = html.replace('./src/' + entry, '/src/' + entry + '?v=' + version);
}
await writeFile('dist/index.html', html.replace('./runtime-config.js', '/runtime-config.js'));
