import { readFileSync } from 'node:fs';
import { model } from './gemini.mjs';
import { candidates, check, client, prepare } from './feed.mjs';
import { cloudModel } from './cloud.mjs';
import { generate, store, sync } from './pipeline.mjs';

process.umask(0o077);
const [action, file] = process.argv.slice(2);
const { MESH_API_URL, MESH_TOKEN, ND_STORE } = process.env;
async function run() {
  const get = client(MESH_API_URL, MESH_TOKEN);
  if (action === 'list') return candidates(get);
  if (action === 'prepare') return prepare(get, file);
  check(ND_STORE && ND_STORE !== ':memory:', 'missing_store');
  const db = store(ND_STORE, MESH_API_URL);
  try {
    if (action === 'sync') return { applied: await sync(db, get) };
    check(action === 'generate' && file, 'missing_arguments');
    const policy = JSON.parse(readFileSync(file, 'utf8'));
    check(policy.allow_gemini_titles === true, 'gemini_processing_not_approved');
    return await generate(db, get, policy, cloudModel(), model);
  } finally {
    db.close();
  }
}

try {
  console.log(JSON.stringify(await run(), null, 2));
} catch (e) {
  console.error(/^[a-z0-9_]{2,48}$/.test(e.message) ? e.message : 'pipeline_failed');
  process.exitCode = 1;
}
