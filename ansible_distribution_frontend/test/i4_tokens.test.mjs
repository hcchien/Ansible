import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const css = await readFile(new URL('../src/styles.css', import.meta.url), 'utf8');
const clean = css.replace(/\/\*[\s\S]*?\*\//g, '');

// Theme-specific leaf rules: group selector, then declarations.
const rules = [...clean.matchAll(/([^{}]+)\{([^{}]*)\}/g)].map((m) => ({
  selector: m[1].trim().replace(/\s+/g, ' '),
  vars: Object.fromEntries([...m[2].matchAll(/(--[\w-]+)\s*:\s*([^;]+);/g)].map((v) => [v[1], v[2].trim()])),
}));

const themes = [
  ['root', ':root', 'light'],
  ['light', '.forum-shell[data-theme="light"]', 'light'],
  ['dark', '.forum-shell[data-theme="dark"]', 'dark'],
  ['auto', ':root, .forum-shell[data-theme="auto"]', 'dark'],
];

function luminance(hex) {
  assert.match(hex ?? '', /^#[0-9a-f]{6}$/i);
  return [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255)
    .map((v) => v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4)
    .reduce((sum, v, i) => sum + v * [0.2126, 0.7152, 0.0722][i], 0);
}
function contrast(a, b) {
  const x = luminance(a), y = luminance(b);
  return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05);
}

let checked = 0;
const root = rules.find((r) => r.selector === ':root').vars;
for (const [name, selector, mode] of themes) {
  const rule = rules.find((r) => r.selector === selector && r.vars['--background']);
  assert.ok(rule, name + ' theme defines a palette');
  const vars = { ...root, ...rule.vars };
  const resolve = (token) => {
    let value = vars['--' + token];
    for (let i = 0; i < 5 && value?.startsWith('var('); i++) {
      value = vars[value.slice(4, -1).trim()];
    }
    return value;
  };
  for (const token of Object.keys(root).filter((k) => /^#[0-9A-F]{6}$/i.test(root[k]))) {
    assert.match(rule.vars[token] ?? '', /^#[0-9A-F]{6}$/i, name + ' ' + token + ' is defined directly');
  }
  assert.equal(resolve('background'), mode === 'light' ? '#F4F5F2' : '#131715');
  assert.equal(resolve('accent'), mode === 'light' ? '#1D5E4E' : '#6BC7AE');

  const pairs = [];
  for (const fg of ['text', 'muted', 'faint', 'accent', 'lavender', 'highlight']) {
    for (const bg of ['background', 'surface', 'background-soft', 'surface-raised', 'surface-deep']) {
      if (fg === 'faint' && bg === 'surface-deep') continue; // Not a pairing specified by I4.
      pairs.push([fg, bg, 4.5]);
    }
  }
  for (const fg of ['warning', 'danger', 'success']) {
    for (const bg of ['background', 'surface', 'background-soft']) pairs.push([fg, bg, 4.5]);
  }
  pairs.push(
    ['on-accent', 'accent', 4.5], ['on-accent', 'primary-hover', 4.5],
    ['on-accent', 'primary-pressed', 4.5], ['accent', 'primary-soft', 4.5],
    ['text', 'primary-soft', 4.5], ['accent-warm', 'background', 4.5],
    ['accent-warm', 'surface', 4.5], ['danger', 'danger-soft', 4.5],
    ['text', 'danger-soft', 4.5], ['border-strong', 'surface', 3],
    ['border-strong', 'background', 3], ['muted', 'surface', 3],
  );
  for (const [fg, bg, minimum] of pairs) {
    const ratio = contrast(resolve(fg), resolve(bg));
    assert.ok(ratio >= minimum, name + ': ' + fg + ' on ' + bg + ' is ' + ratio.toFixed(2));
    checked++;
  }
}
for (const dead of ['muted-fill', 'rule-soft', 'ochre', 'ink-muted', 'serif-en', 'glow', 'navy', 'sky']) {
  assert.ok(!rules.some((r) => ('--' + dead) in r.vars), 'unused token removed: --' + dead);
}
assert.doesNotMatch(css, /#D94EE8|#E876F0/i);
assert.match(root['--sans'], /^-apple-system, BlinkMacSystemFont, "PingFang TC", "Noto Sans TC"/);
assert.match(root['--mono'], /^ui-monospace,/);
for (const r of [...clean.matchAll(/([^{}]+)\{([^{}]*)\}/g)]) {
  if (['.mobile-compose-fab', '.mobile-tab.center', '.mobile-tab.center:hover'].includes(r[1].trim())) {
    const color = r[2].match(/(?:^|;)\s*color:\s*([^;]+);/);
    if (color) assert.equal(color[1].trim(), 'var(--on-accent)', r[1].trim());
  }
}
console.log('ok - I4 theme tokens and contrast (' + checked + ' pairs)');
