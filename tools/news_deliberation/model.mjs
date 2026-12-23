import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { createRequire } from 'node:module';
import { check, safe } from './feed.mjs';
import { draftSchema } from './draft.mjs';

const Ajv = createRequire(import.meta.url)('ajv');
export const promptVersion = 'tw-policy-1';
export function prompt(topic, evidence) {
  check(safe(topic) && topic.length <= 100, 'invalid_topic');
  const input =
    '請以「' +
    topic +
    '」為討論範圍，用繁體中文撰寫公民審議題。只引用下列標題，請勿假設已讀過內文。\n' +
    Object.entries(evidence)
      .map(([key, d]) => key + ' ' + JSON.stringify(d.text))
      .join('\n');
  check(Buffer.byteLength(input) <= 6000, 'input_budget');
  return input;
}

export function localModel(binary) {
  return async (input, evidence) => {
    const proc = promisify(execFile)(binary, [], {
      timeout: 90000,
      maxBuffer: 32768,
      env: { LANG: 'zh_TW.UTF-8' },
    });
    proc.child.stdin.on('error', () => {});
    proc.child.stdin.end(input);
    let result;
    try {
      result = JSON.parse((await proc).stdout);
    } catch {
      throw new Error('model_failed');
    }
    check(
      Array.isArray(result?.evidence_refs) &&
        ['context', 'language', 'duplicate_candidates'].every((k) => !Object.hasOwn(result, k)),
      'invalid_draft',
    );
    const context = result.evidence_refs
      .map((key) => {
        check(Object.hasOwn(evidence, key), 'invalid_citation');
        return '[' + key + '] ' + evidence[key].text;
      })
      .join(' ／ ');
    return { ...result, context, language: 'zh-TW', duplicate_candidates: [] };
  };
}

const compact = (s) =>
  s
    .normalize('NFKC')
    .replace(/[\s\p{P}]/gu, '')
    .toLowerCase();
export function validate(response, evidence) {
  const validate = new Ajv({ strict: true }).compile(draftSchema(Object.keys(evidence)));
  check(validate(response), 'invalid_draft');
  const { title, prompt, context, anchor_text, seed_statements, uncertainty, rationale, evidence_refs } =
    response;
  const statements = [anchor_text, ...seed_statements];
  const texts = [title, prompt, ...statements, uncertainty, rationale];
  check(
    texts.every(
      (t) =>
        safe(t) &&
        /\p{Script=Han}/u.test(t) &&
        !/顯然|大家都|唯一正確|難道|罪犯|罪大惡極|一定要|毫無疑問/.test(t),
    ),
    'unsafe_output',
  );
  check(
    /[？?]$/.test(prompt) &&
      statements.every((s) => !/[?？；;]|。.+|並且|同時應/.test(s) && /應|宜|可考慮/.test(s)),
    'not_a_position',
  );
  check(new Set(statements.map(compact)).size === statements.length, 'duplicate_position');
  const support = evidence_refs.map((k) => evidence[k].text);
  check(
    context === evidence_refs.map((key) => '[' + key + '] ' + evidence[key].text).join(' ／ '),
    'unsupported_context',
  );
  for (const n of texts
    .join(' ')
    .normalize('NFKC')
    .match(/\d+(?:\.\d+)?/g) || []) {
    check(
      support.some((s) => (s.normalize('NFKC').match(/\d+(?:\.\d+)?/g) || []).includes(n)),
      'unsupported_number',
    );
  }
  for (const [, quote] of texts.join(' ').matchAll(/「([^」]+)」/g)) {
    check(
      support.some((s) => s.includes(quote)),
      'unsupported_quote',
    );
  }
  return response;
}
