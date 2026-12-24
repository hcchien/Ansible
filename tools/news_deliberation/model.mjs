import { createRequire } from 'node:module';
import { check, safe } from './feed.mjs';
import { draftSchema } from './draft.mjs';

const Ajv = createRequire(import.meta.url)('ajv');
export { promptVersion } from './gemini.mjs';
export function prompt(topic, evidence) {
  check(safe(topic) && topic.length <= 100, 'invalid_topic');
  const input = JSON.stringify({ topic, titles: Object.values(evidence).map((d) => d.text) });
  check(Buffer.byteLength(input) <= 6000, 'input_budget');
  return input;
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
  const remaining = new Set(evidence_refs);
  for (const { ref, focus } of response.source_focus) {
    check(remaining.delete(ref), 'invalid_focus_reference');
    const headline = evidence[ref].text.normalize('NFKC');
    const normalized = focus.normalize('NFKC');
    check(
      safe(focus) &&
        !/[0-9「」『』“”"]/.test(normalized) &&
        [...normalized.matchAll(/(?=(\p{Script=Han}{2}))/gu)].some(([, word]) => headline.includes(word)),
      'unsupported_focus',
    );
  }
  check(remaining.size === 0, 'missing_focus');
  const statements = [anchor_text, ...seed_statements];
  const texts = [title, prompt, ...statements, uncertainty, rationale, ...response.source_focus.map((r) => r.focus)];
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
