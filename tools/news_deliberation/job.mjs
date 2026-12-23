import pg from 'pg';
import { readFileSync } from 'node:fs';
import { automatic } from './automatic.mjs';
import { client, check } from './feed.mjs';
import { model } from './gemini.mjs';

async function main() {
  const { MESH_API_URL: url, MESH_TOKEN, BATCH_EXECUTION, PGPASSWORD } = process.env;
  const db = new pg.Client({
    host: '/cloudsql/elix-498805:asia-east1:elix-dev',
    database: 'ansible_relay_prod',
    user: 'elix_nd_writer',
    password: PGPASSWORD,
    connectionTimeoutMillis: 15000,
    statement_timeout: 15000,
  });
  async function metadata(path) {
    const res = await fetch(
      'http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/' + path,
      { headers: { 'Metadata-Flavor': 'Google' }, signal: AbortSignal.timeout(10000) },
    );
    check(res.ok, 'metadata_failed');
    return res;
  }
  const id = await (await metadata('identity?audience=' + encodeURIComponent(url))).text();
  const get = client(url, MESH_TOKEN, (path, opts) =>
    fetch(path, { ...opts, headers: { ...opts.headers, 'X-Serverless-Authorization': 'Bearer ' + id } }),
  );
  const sources = JSON.parse(readFileSync(new URL('./sources.json', import.meta.url)));
  const infer = async (body) => {
    const { access_token } = await (await metadata('token')).json();
    const res = await fetch(
      'https://aiplatform.googleapis.com/v1/projects/elix-498805/locations/global/publishers/google/models/' +
        model +
        ':generateContent',
      {
        method: 'POST',
        headers: { Authorization: 'Bearer ' + access_token, 'Content-Type': 'application/json' },
        body: JSON.stringify(body),
        redirect: 'error',
        signal: AbortSignal.timeout(90000),
      },
    );
    check(res.ok, 'vertex_' + res.status);
    const result = await res.json();
    console.log(JSON.stringify({ model, tokens: result.usageMetadata?.totalTokenCount }));
    return result;
  };
  await db.connect();
  try {
    const stats = await automatic(db, get, sources, BATCH_EXECUTION, infer);
    console.log(JSON.stringify(stats));
    if (stats.failed) process.exitCode = 1;
  } finally {
    await db.end();
  }
}
main().catch((err) => {
  console.error(
    JSON.stringify({
      reason: /^[a-z0-9_]{1,40}$/.test(err.message) ? err.message : 'job_failed',
      code: err.code?.slice(0, 8),
    }),
  );
  process.exitCode = 1;
});
