import { check } from './feed.mjs';
import { requestBody, parseResult, model, promptVersion } from './gemini.mjs';

async function main() {
  const { ND_PROJECT: project, ND_BUCKET: bucket, ND_REQUEST: id } = process.env;
  check(/^[a-f0-9]{64}$/.test(id), 'missing_request');
  const meta = await fetch(
    'http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token',
    { headers: { 'Metadata-Flavor': 'Google' }, signal: AbortSignal.timeout(5000) },
  );
  check(meta.ok, 'metadata_failed');
  const { access_token } = await meta.json();
  async function call(url, stage, body) {
    const res = await fetch(url, {
      method: body ? 'POST' : 'GET',
      redirect: 'error',
      signal: AbortSignal.timeout(90000),
      headers: { Authorization: 'Bearer ' + access_token, 'Content-Type': 'application/json' },
      body: body && JSON.stringify(body),
    });
    check(res.ok, stage + '_' + res.status);
    return res.json();
  }
  const input = await call(
    'https://storage.googleapis.com/storage/v1/b/' + bucket + '/o/input%2F' + id + '?alt=media',
    'input',
  );
  check(
    input.promptVersion === promptVersion && input.model === model && input.expiry > Date.now(),
    'invalid_request',
  );
  const result = await call(
    'https://aiplatform.googleapis.com/v1/projects/' +
      project +
      '/locations/global/publishers/google/models/' +
      model +
      ':generateContent',
    'vertex',
    requestBody(input),
  );
  const proposal = parseResult(result);
  check(input.expiry > Date.now(), 'expired');
  await call(
    'https://storage.googleapis.com/upload/storage/v1/b/' +
      bucket +
      '/o?uploadType=media&ifGenerationMatch=0&name=output%2F' +
      id,
    'output',
    { id, model, promptVersion, proposal },
  );
  console.log(
    JSON.stringify({
      model,
      version: result.modelVersion,
      tokens: result.usageMetadata?.totalTokenCount,
    }),
  );
}
main().catch((e) => {
  console.error(/^[a-z0-9_]{1,40}$/.test(e.message) ? e.message : 'worker_failed');
  process.exitCode = 1;
});
