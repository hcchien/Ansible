import { randomUUID } from 'node:crypto';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { check, digest } from './feed.mjs';
import { model, promptVersion, requestBody } from './gemini.mjs';

const project = 'elix-498805';
const bucket = 'gs://' + project + '-nd-private/';
async function command(args, input) {
  const env = { ...process.env };
  delete env.MESH_TOKEN;
  delete env.MESH_DATABASE_URL;
  const p = promisify(execFile)('gcloud', [...args, '--project=' + project, '--quiet'], {
    env,
    timeout: 240000,
    maxBuffer: 65536,
  });
  p.child.stdin.on('error', () => {});
  p.child.stdin.end(input);
  try {
    return (await p).stdout;
  } catch {
    throw Error('cloud_' + args[1] + '_failed');
  }
}

export function cloudModel(run = command) {
  return async (input, evidence, expiry) => {
    const data = { ...JSON.parse(input), expiry, model, promptVersion };
    requestBody(data);
    // Each admitted attempt writes immutable input and output objects.
    const id = digest([data, randomUUID()]);
    await run(
      ['storage', 'cp', '-', bucket + 'input/' + id, '--if-generation-match=0'],
      JSON.stringify(data),
    );
    await run([
      'run',
      'jobs',
      'execute',
      'elix-nd-gemini',
      '--region=asia-east1',
      '--wait',
      '--update-env-vars=ND_REQUEST=' + id,
    ]);
    const out = JSON.parse(await run(['storage', 'cat', bucket + 'output/' + id]));
    check(out.id === id && out.model === model && out.promptVersion === promptVersion, 'wrong_response');
    const result = out.proposal;
    check(
      Array.isArray(result?.evidence_refs) &&
        ['context', 'language', 'duplicate_candidates'].every((k) => !Object.hasOwn(result, k)),
      'invalid_draft',
    );
    const context = result.evidence_refs
      .map((k) => {
        check(Object.hasOwn(evidence, k), 'invalid_citation');
        return '[' + k + '] ' + evidence[k].text;
      })
      .join(' ／ ');
    return { ...result, context, language: 'zh-TW', duplicate_candidates: [] };
  };
}
