// Draft-07 contract for a proposed model response. Never pass it to Create.
import { schemas } from '../consensus_p0/contract.mjs';

const text = (maxLength) => ({ type: 'string', pattern: '\\S', maxLength });
const list = (items, minItems, maxItems) => ({
  type: 'array', items, minItems, maxItems, uniqueItems: true,
});
const closed = (properties) => ({
  type: 'object', properties, required: Object.keys(properties), additionalProperties: false,
});
const { title, prompt, context, anchor_text, seed_statements } = schemas.Create.properties;
const nonblank = (field) => text(field.maxLength);

// The server binds each opaque evidence key to one approved article revision and field.
// The model can only cite evidence and existing issues provided in this request.
export function draftSchema(evidenceKeys, existingIssues = []) {
  const keys = [...new Set(evidenceKeys)];
  if (keys.length < 2) throw new Error('insufficient_evidence');
  return closed({
    title: nonblank(title),
    prompt: nonblank(prompt),
    context: nonblank(context),
    anchor_text: nonblank(anchor_text),
    seed_statements: list(nonblank(seed_statements.items), seed_statements.minItems, 10),
    evidence_refs: list({ enum: keys }, 2, 10),
    source_focus: list(closed({ ref: { enum: keys }, focus: text(80) }), 2, 10),
    uncertainty: text(1000),
    duplicate_candidates: existingIssues.length
      ? list({ enum: [...new Set(existingIssues)] }, 0, 10)
      : { type: 'array', maxItems: 0 },
    language: { const: 'zh-TW' },
    rationale: text(1000),
  });
}
