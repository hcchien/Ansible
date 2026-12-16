// Input keys and ticket belong to exactly one exchange. The session authority
// supplies them out of band. Never infer a successful action from HTTP status.
const path = '/trusted-chain/v1/exchange';
const utf8 = new TextEncoder();
const join = (...parts) => new Uint8Array(parts.flatMap((p) => [...p]));
const check = (ok) => {
  if (!ok) throw new Error('verification_pending');
};

export async function exchangeWitness(
  command,
  grant,
  post,
  now = () => Math.floor(Date.now() / 1000),
) {
  const { ticket, request, response, expires } = grant;
  const current = () =>
    check(
      Number.isSafeInteger(expires) &&
        expires > now() &&
        expires <= now() + 120 &&
        grant.action === command.action,
    );
  try {
    current();
    check(
      [ticket, request, response].every(
        (k) => k instanceof Uint8Array && k.length === 32 && k.some(Boolean),
      ),
    );
    const key = (bytes, usage) => crypto.subtle.importKey('raw', bytes, 'AES-GCM', false, [usage]);
    const iv = crypto.getRandomValues(new Uint8Array(12));
    const sealed = await crypto.subtle.encrypt(
      {
        name: 'AES-GCM',
        iv,
        additionalData: join(utf8.encode('elix:cv:request:v1:POST:' + path + ':'), ticket),
      },
      await key(request, 'encrypt'),
      utf8.encode(JSON.stringify(command)),
    );
    const body = join(ticket, iv, new Uint8Array(sealed));
    const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', body));
    current();
    const res = await post(path, {
      method: 'POST',
      credentials: 'omit',
      referrerPolicy: 'no-referrer',
      cache: 'no-store',
      redirect: 'error',
      headers: { 'Content-Type': 'application/octet-stream' },
      body,
      signal: AbortSignal.timeout(15000),
    });
    check(res.status === 200 && res.headers.get('content-type') === 'application/octet-stream');
    const bytes = new Uint8Array(await res.arrayBuffer());
    check(bytes.length >= 28 && bytes.length <= 16384);
    const plain = await crypto.subtle.decrypt(
      {
        name: 'AES-GCM',
        iv: bytes.slice(0, 12),
        additionalData: join(utf8.encode('elix:cv:response:v1:'), digest),
      },
      await key(response, 'decrypt'),
      bytes.slice(12),
    );
    current();
    return JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(plain));
  } catch {
    throw new Error('verification_pending');
  } finally {
    for (const v of [request, response, ticket]) if (v instanceof Uint8Array) v.fill(0);
  }
}
