import { parentPort } from 'node:worker_threads';
import { readFileSync, existsSync } from 'node:fs';
import { createRequire } from 'node:module';
import { pathToFileURL } from 'node:url';
import { OG_THEME } from './og_theme.mjs';

const assets = new URL('../og-assets/', import.meta.url);

async function initialize() {
  const bundledWasm = new URL('resvg/index_bg.wasm', assets);
  const wasmUrl = existsSync(bundledWasm)
    ? bundledWasm
    : pathToFileURL(createRequire(import.meta.url).resolve('@resvg/resvg-wasm/index_bg.wasm'));
  const { initWasm, Resvg } = await import(new URL('./index.mjs', wasmUrl).href);
  await initWasm(readFileSync(wasmUrl));
  const fontBuffers = ['NotoSansTC-Regular.otf', 'NotoSansTC-Bold.otf']
    .map((name) => readFileSync(new URL(name, assets)));
  return (svg) => {
    let renderer;
    let image;
    try {
      renderer = new Resvg(svg, {
        font: {
          fontBuffers,
          defaultFontFamily: OG_THEME.fontFamily,
          sansSerifFamily: OG_THEME.fontFamily,
        },
        languages: ['zh-TW'],
        fitTo: { mode: 'original' },
      });
      image = renderer.render();
      if (image.width !== OG_THEME.width || image.height !== OG_THEME.height) {
        throw new Error('Unexpected OG image dimensions');
      }
      return Buffer.from(image.asPng());
    } finally {
      image?.free();
      renderer?.free();
    }
  };
}

let rendering;
parentPort.on('message', async ({ id, svg }) => {
  try {
    rendering ??= initialize();
    const render = await rendering;
    parentPort.postMessage({ id, png: render(svg) });
  } catch (error) {
    parentPort.postMessage({ id, error: String(error?.message ?? error) });
  }
});
