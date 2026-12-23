import { isAbsolute } from 'node:path';
import { readFileSync } from 'node:fs';
import { release } from 'node:os';
import { candidates, check, client, digest, prepare } from './feed.mjs';
import { localModel } from './model.mjs';
import { generate, store, sync } from './pipeline.mjs';

process.umask(0o077);
const [action, file] = process.argv.slice(2);
const { MESH_API_URL, MESH_TOKEN, ND_STORE, ND_MODEL } = process.env;
async function run() {
  const get = client(MESH_API_URL, MESH_TOKEN);
  if (action === 'list') return candidates(get);
  if (action === 'prepare') return prepare(get, file);
  check(ND_STORE && ND_STORE !== ':memory:', 'missing_store');
  const db = store(ND_STORE, MESH_API_URL);
  try {
    if (action === 'sync') return { applied: await sync(db, get) };
    check(action === 'generate' && file && ND_MODEL && isAbsolute(ND_MODEL), 'missing_arguments');
    const policy = JSON.parse(readFileSync(file, 'utf8'));
    check(policy.allow_local_titles === true, 'local_processing_not_approved');
    const version =
      'apple-system-default/darwin-' + release() + '/' + digest(readFileSync(ND_MODEL)).slice(0, 12);
    return await generate(db, get, policy, localModel(ND_MODEL), version);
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
