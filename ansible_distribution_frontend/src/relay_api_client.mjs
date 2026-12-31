const DEFAULT_SESSION_TOKEN_KEY = 'trisaura.web_session_token';

export class RelayApiError extends Error {
  constructor(message, { status, code, detail, body, retryAfter, headers } = {}) {
    super(message);
    this.name = 'RelayApiError';
    this.status = status;
    this.code = code;
    this.detail = detail;
    this.body = body;
    this.retryAfter = retryAfter;
    this.headers = headers ?? {};
  }
}

export function createRelayApiClient({
  relayBaseUrl,
  fetchImpl = globalThis.fetch,
  // storage and sessionTokenKey are accepted for backward compatibility but no longer used for auth.
  // Authentication is now handled via httpOnly session cookies set by the relay.
  storage: _storage = globalThis.localStorage,
  sessionTokenKey: _sessionTokenKey = DEFAULT_SESSION_TOKEN_KEY,
}) {
  assertFetch(fetchImpl);

  async function getJson(path, options = {}) {
    return requestJson('GET', path, undefined, options);
  }

  async function postJson(path, body = {}, options = {}) {
    return requestJson('POST', path, body, options);
  }

  async function putJson(path, body = {}, options = {}) {
    return requestJson('PUT', path, body, options);
  }

  async function patchJson(path, body = {}, options = {}) {
    return requestJson('PATCH', path, body, options);
  }

  async function deleteJson(path, body = {}, options = {}) {
    return requestJson('DELETE', path, body, options);
  }

  async function requestJson(method, path, body, options) {
    const headers = { accept: 'application/json' };

    if (body !== undefined) {
      headers['content-type'] = 'application/json';
    }
    if (options.headers && typeof options.headers === 'object') {
      for (const [key, value] of Object.entries(options.headers)) {
        if (value !== undefined && value !== null) {
          headers[key] = String(value);
        }
      }
    }

    const credentials = options.authenticated === true ? 'same-origin' : 'omit';

    const response = await fetchImpl(`${trimTrailingSlash(relayBaseUrl)}${path}`, {
      method,
      ...(options.signal ? { signal: options.signal } : {}),
      ...(options.keepalive === true ? { keepalive: true } : {}),
      credentials,
      headers,
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const responseBody = await parseResponseBody(response);
    const responseHeaders = extractResponseHeaders(response);

    if (!response.ok) {
      throw new RelayApiError(
        responseBody?.error ?? `request failed with HTTP ${response.status}`,
        {
          status: response.status,
          code: responseBody?.error,
          detail: responseBody?.detail,
          body: responseBody,
          retryAfter: response.headers?.get?.('retry-after') ?? undefined,
          headers: responseHeaders,
        },
      );
    }

    if (options.withMeta === true) {
      return { status: response.status, body: responseBody, headers: responseHeaders };
    }

    // Some relay contracts encode meaning in the success status code
    // (e.g. report duplicate collapse: 201 created vs 200 existing).
    if (options.withStatus === true) {
      return { status: response.status, body: responseBody };
    }

    return responseBody;
  }

  return { getJson, postJson, putJson, patchJson, deleteJson };
}

export function trimTrailingSlash(value) {
  return value.replace(/\/+$/, '');
}

function assertFetch(fetchImpl) {
  if (typeof fetchImpl !== 'function') {
    throw new TypeError('fetchImpl is required');
  }
}

function extractResponseHeaders(response) {
  const get = (name) => {
    if (!response?.headers) return null;
    if (typeof response.headers.get === 'function') return response.headers.get(name);
    const lower = name.toLowerCase();
    for (const [k, v] of Object.entries(response.headers)) {
      if (k.toLowerCase() === lower) return v == null ? null : String(v);
    }
    return null;
  };
  return {
    etag: get('etag'),
    retryAfter: get('retry-after'),
    idempotencyReplayed: get('idempotency-replayed'),
    cacheControl: get('cache-control'),
  };
}

async function parseResponseBody(response) {
  try {
    return await response.json();
  } catch (_error) {
    return null;
  }
}
