export const PRODUCTION_PROJECT_REF = 'kzjaonblcijfynimauti';

export const ACCOUNTS = Object.freeze([
  { key: 'artistA', emailEnv: 'E2E_ARTIST_A_EMAIL', passwordEnv: 'E2E_ARTIST_A_PASSWORD', role: null, artistStatus: 'published' },
  { key: 'artistB', emailEnv: 'E2E_ARTIST_B_EMAIL', passwordEnv: 'E2E_ARTIST_B_PASSWORD', role: null, artistStatus: 'pending' },
  { key: 'admin', emailEnv: 'E2E_ADMIN_EMAIL', passwordEnv: 'E2E_ADMIN_PASSWORD', role: 'admin', artistStatus: null },
  { key: 'moderator', emailEnv: 'E2E_MODERATOR_EMAIL', passwordEnv: 'E2E_MODERATOR_PASSWORD', role: 'moderator', artistStatus: null },
  { key: 'finance', emailEnv: 'E2E_FINANCE_EMAIL', passwordEnv: 'E2E_FINANCE_PASSWORD', role: 'finance', artistStatus: null },
  { key: 'ordinary', emailEnv: 'E2E_ORDINARY_EMAIL', passwordEnv: 'E2E_ORDINARY_PASSWORD', role: null, artistStatus: null }
]);

export class E2EError extends Error {
  constructor(code, message) {
    super(message);
    this.name = 'E2EError';
    this.code = code;
  }
}

const fail = (code, message) => { throw new E2EError(code, message); };

function required(env, name) {
  const value = env[name];
  if (typeof value !== 'string' || !value.trim()) {
    fail('MISSING_E2E_VARIABLE', `${name} est obligatoire`);
  }
  return value.trim();
}

function rejectProduction(value) {
  if (String(value || '').toLowerCase().includes(PRODUCTION_PROJECT_REF)) {
    fail('PRODUCTION_TARGET_FORBIDDEN', 'Le projet de production est interdit pour les tests E2E');
  }
}

function parseOrigin(value, label) {
  rejectProduction(value);
  let url;
  try { url = new URL(value); } catch {
    fail('INVALID_URL', `${label} doit être une URL absolue`);
  }
  if (url.username || url.password || url.search || url.hash || url.pathname !== '/') {
    fail('INVALID_URL', `${label} ne doit contenir ni identifiants, chemin, query ni fragment`);
  }
  rejectProduction(url.hostname);
  return url;
}

export function validateTarget(env = {}) {
  const mode = required(env, 'E2E_TARGET_MODE');
  if (!['local', 'staging'].includes(mode)) {
    fail('INVALID_TARGET_MODE', 'E2E_TARGET_MODE doit être local ou staging');
  }

  const ref = required(env, 'E2E_PROJECT_REF').toLowerCase();
  rejectProduction(ref);
  const api = parseOrigin(required(env, 'E2E_API_URL'), 'E2E_API_URL');

  if (mode === 'local') {
    const host = api.hostname.replace(/^\[|\]$/g, '');
    if (ref !== 'local' || api.protocol !== 'http:' ||
        !['localhost', '127.0.0.1', '::1'].includes(host) || api.port !== '54321') {
      fail('INVALID_LOCAL_TARGET', 'Local autorisé uniquement sur localhost/127.0.0.1/[::1]:54321 avec E2E_PROJECT_REF=local');
    }
  } else {
    if (!/^[a-z0-9]{20}$/.test(ref)) {
      fail('INVALID_PROJECT_REF', 'E2E_PROJECT_REF staging invalide');
    }
    const allowed = (env.E2E_ALLOWED_STAGING_REFS || '')
      .split(/[\s,]+/)
      .map(value => value.trim().toLowerCase())
      .filter(Boolean);
    if (!allowed.includes(ref)) {
      fail('STAGING_NOT_ALLOWLISTED', 'La référence staging doit figurer explicitement dans E2E_ALLOWED_STAGING_REFS');
    }
    if (api.protocol !== 'https:' || api.hostname !== `${ref}.supabase.co` || api.port) {
      fail('STAGING_TARGET_MISMATCH', 'L’URL doit être https://<E2E_PROJECT_REF>.supabase.co');
    }
  }

  const browser = parseOrigin(required(env, 'E2E_BROWSER_URL'), 'E2E_BROWSER_URL');
  if (browser.origin !== api.origin) {
    fail('BROWSER_TARGET_MISMATCH', 'E2E_BROWSER_URL doit être exactement la même origine que E2E_API_URL');
  }

  const runId = required(env, 'E2E_RUN_ID');
  if (!/^[a-z0-9][a-z0-9-]{2,31}$/.test(runId)) {
    fail('INVALID_RUN_ID', 'E2E_RUN_ID doit contenir 3 à 32 caractères minuscules, chiffres ou tirets');
  }

  const reuse = env.E2E_REUSE_EXISTING ?? 'false';
  if (!['true', 'false'].includes(reuse)) {
    fail('INVALID_REUSE_FLAG', 'E2E_REUSE_EXISTING doit être true ou false');
  }

  return {
    mode,
    projectRef: ref,
    apiUrl: api.origin,
    browserUrl: browser.origin,
    runId,
    reuseExisting: reuse === 'true'
  };
}

function jwtPayload(key) {
  const parts = key.split('.');
  if (parts.length !== 3) return null;
  try {
    return JSON.parse(Buffer.from(parts[1], 'base64url').toString('utf8'));
  } catch {
    return null;
  }
}

export function validatePublishableKey(env = {}) {
  const key = required(env, 'E2E_PUBLISHABLE_KEY');
  const payload = jwtPayload(key);
  if (/\s/.test(key) || key.startsWith('sb_secret_') || payload?.role === 'service_role') {
    fail('SERVICE_KEY_IN_BROWSER', 'Une clé service ne peut pas être utilisée dans le navigateur');
  }
  if (!key.startsWith('sb_publishable_') && payload?.role !== 'anon') {
    fail('INVALID_PUBLISHABLE_KEY', 'Clé publishable ou JWT anon obligatoire');
  }
  return key;
}

export function validateServiceKey(env = {}) {
  const key = required(env, 'E2E_SERVICE_ROLE_KEY');
  const payload = jwtPayload(key);
  if (key.startsWith('sb_publishable_') || payload?.role === 'anon' || payload?.role === 'authenticated') {
    fail('INVALID_SERVICE_KEY', 'E2E_SERVICE_ROLE_KEY ne doit pas être une clé navigateur');
  }
  if (!key.startsWith('sb_secret_') && payload?.role !== 'service_role') {
    fail('INVALID_SERVICE_KEY', 'Clé service Supabase invalide');
  }
  return key;
}

export function validateConfig(env = {}) {
  const target = validateTarget(env);
  const publishableKey = validatePublishableKey(env);
  const serviceKey = validateServiceKey(env);
  if (serviceKey === publishableKey) {
    fail('KEY_COLLISION', 'La clé service et la clé publishable doivent être distinctes');
  }

  const emails = new Set();
  const accounts = ACCOUNTS.map(spec => {
    const email = required(env, spec.emailEnv).toLowerCase();
    const password = required(env, spec.passwordEnv);
    if (!/^[a-z0-9._%+-]+@[a-z0-9.-]+\.test$/i.test(email)) {
      fail('INVALID_TEST_EMAIL', `${spec.emailEnv} doit utiliser le domaine réservé .test`);
    }
    if (emails.has(email)) fail('DUPLICATE_TEST_EMAIL', 'Les six e-mails doivent être distincts');
    if (password.length < 12) fail('INVALID_TEST_PASSWORD', `${spec.passwordEnv} doit contenir au moins 12 caractères`);
    emails.add(email);
    return { ...spec, email, password };
  });

  return { ...target, publishableKey, serviceKey, accounts };
}

export function browserConfig(env = {}) {
  const target = validateTarget(env);
  const publishableKey = validatePublishableKey(env);
  return { url: target.browserUrl, publishableKey };
}
