/** Google Cloud reCAPTCHA Enterprise, scoped to protected user actions. */
export const WEB_RECAPTCHA_PLATFORM = 'web_recaptcha';

export function buildRecaptchaProof(token) {
  const trimmed = typeof token === 'string' ? token.trim() : '';
  if (!trimmed) throw new Error('recaptcha_missing_token');
  return { platform: WEB_RECAPTCHA_PLATFORM, token: trimmed };
}

export function createRecaptchaIntegrityProvider({
  siteKey,
  recaptchaApi,
  documentLike = globalThis.document,
  windowLike = globalThis,
  timeoutMs = 15_000,
} = {}) {
  let loading;
  const getApi = () => recaptchaApi ?? windowLike.grecaptcha?.enterprise;

  function withTimeout(work) {
    let timer;
    return Promise.race([
      work,
      new Promise((_, reject) => {
        timer = setTimeout(() => reject(new Error('recaptcha_timeout')), timeoutMs);
      }),
    ]).finally(() => clearTimeout(timer));
  }

  async function loadApi() {
    if (!siteKey) throw new Error('recaptcha_site_key_unconfigured');
    if (getApi()?.ready && getApi()?.execute) return getApi();
    if (!documentLike?.head) throw new Error('recaptcha_sdk_unavailable');
    if (!loading) {
      let script;
      loading = withTimeout(new Promise((resolve, reject) => {
        script = documentLike.createElement('script');
        script.src = `https://www.google.com/recaptcha/enterprise.js?render=${encodeURIComponent(siteKey)}`;
        script.async = true;
        script.onerror = () => reject(new Error('recaptcha_script_unavailable'));
        script.onload = () => {
          const api = getApi();
          // enterprise.js first installs a ready queue, then asynchronously
          // loads the SDK from gstatic. Script load is not SDK readiness.
          if (!api?.ready) return reject(new Error('recaptcha_sdk_unavailable'));
          api.ready(() => {
            const readyApi = getApi();
            if (readyApi?.execute) resolve(readyApi);
            else reject(new Error('recaptcha_sdk_unavailable'));
          });
        };
        documentLike.head.appendChild(script);
      })).catch((error) => {
        script?.remove();
        loading = null;
        throw error;
      });
    }
    return loading;
  }

  async function prepare() {
    const api = await loadApi();
    await withTimeout(new Promise((resolve) => api.ready(resolve)));
    return api;
  }

  return {
    platform: WEB_RECAPTCHA_PLATFORM,
    isAvailable() {
      return Boolean(siteKey && (getApi()?.execute || documentLike?.head));
    },
    prepare,
    async execute(action) {
      const api = await prepare();
      try {
        const token = await withTimeout(Promise.resolve().then(() => api.execute(siteKey, { action })));
        return buildRecaptchaProof(token);
      } catch (error) {
        if (String(error?.message).startsWith('recaptcha_')) throw error;
        throw new Error('recaptcha_execution_failed');
      }
    },
  };
}
