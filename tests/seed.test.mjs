import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { validateTarget, validateConfig, browserConfig, E2EError } from './e2e-target.mjs';
import { runSeed } from './seed.mjs';

const validEnv = (extra = {}) => ({
  E2E_TARGET_MODE: 'local',
  E2E_PROJECT_REF: 'local',
  E2E_API_URL: 'http://127.0.0.1:54321',
  E2E_BROWSER_URL: 'http://127.0.0.1:54321',
  E2E_RUN_ID: 'local-run-001',
  E2E_REUSE_EXISTING: 'false',
  E2E_PUBLISHABLE_KEY: 'sb_publishable_test_key',
  E2E_SERVICE_ROLE_KEY: 'sb_secret_test_key',
  E2E_ARTIST_A_EMAIL: 'artist-a@example.test',
  E2E_ARTIST_A_PASSWORD: 'test-password-artist-a',
  E2E_ARTIST_B_EMAIL: 'artist-b@example.test',
  E2E_ARTIST_B_PASSWORD: 'test-password-artist-b',
  E2E_ADMIN_EMAIL: 'admin@example.test',
  E2E_ADMIN_PASSWORD: 'test-password-admin',
  E2E_MODERATOR_EMAIL: 'moderator@example.test',
  E2E_MODERATOR_PASSWORD: 'test-password-moderator',
  E2E_FINANCE_EMAIL: 'finance@example.test',
  E2E_FINANCE_PASSWORD: 'test-password-finance',
  E2E_ORDINARY_EMAIL: 'ordinary@example.test',
  E2E_ORDINARY_PASSWORD: 'test-password-ordinary',
  ...extra
});

test('local target accepts only the explicit local Supabase endpoint', () => {
  const target = validateTarget(validEnv());
  assert.equal(target.projectRef, 'local');
  assert.equal(target.apiUrl, 'http://127.0.0.1:54321');
  assert.throws(() => validateTarget(validEnv({
    E2E_API_URL: 'http://127.0.0.1:54322',
    E2E_BROWSER_URL: 'http://127.0.0.1:54322'
  })), { code: 'INVALID_LOCAL_TARGET' });
});

test('production project is rejected before client creation', async () => {
  let clientCreations = 0;
  await assert.rejects(
    runSeed({
      env: {
        E2E_TARGET_MODE: 'staging',
        E2E_PROJECT_REF: 'kzjaonblcijfynimauti'
      },
      clientFactory: async () => { clientCreations += 1; }
    }),
    { code: 'PRODUCTION_TARGET_FORBIDDEN' }
  );
  assert.equal(clientCreations, 0);
});

test('staging requires an explicit positive allow-list', () => {
  const staging = validEnv({
    E2E_TARGET_MODE: 'staging',
    E2E_PROJECT_REF: 'aaaaaaaaaaaaaaaaaaaa',
    E2E_API_URL: 'https://aaaaaaaaaaaaaaaaaaaa.supabase.co',
    E2E_BROWSER_URL: 'https://aaaaaaaaaaaaaaaaaaaa.supabase.co',
    E2E_ALLOWED_STAGING_REFS: 'aaaaaaaaaaaaaaaaaaaa'
  });
  assert.equal(validateTarget(staging).mode, 'staging');
  assert.throws(() => validateTarget({
    ...staging,
    E2E_ALLOWED_STAGING_REFS: ''
  }), { code: 'STAGING_NOT_ALLOWLISTED' });
});

test('generic Supabase environment variables cannot act as fallbacks', () => {
  assert.throws(() => validateTarget({
    SUPABASE_URL: 'http://127.0.0.1:54321',
    SUPABASE_SERVICE_ROLE_KEY: 'sb_secret_not-used'
  }), { code: 'MISSING_E2E_VARIABLE' });
});

test('browser config never contains the service key', () => {
  const config = browserConfig(validEnv());
  assert.deepEqual(Object.keys(config).sort(), ['publishableKey', 'url']);
  assert.equal(config.publishableKey, 'sb_publishable_test_key');
});

test('all six accounts must use unique reserved .test emails and long passwords', () => {
  const config = validateConfig(validEnv());
  assert.equal(config.accounts.length, 6);
  assert.equal(new Set(config.accounts.map(account => account.email)).size, 6);
  assert.throws(() => validateConfig(validEnv({
    E2E_FINANCE_EMAIL: 'admin@example.test'
  })), { code: 'DUPLICATE_TEST_EMAIL' });
  assert.throws(() => validateConfig(validEnv({
    E2E_ADMIN_EMAIL: 'admin@gmail.com'
  })), { code: 'INVALID_TEST_EMAIL' });
  assert.throws(() => validateConfig(validEnv({
    E2E_ADMIN_PASSWORD: 'short'
  })), { code: 'INVALID_TEST_PASSWORD' });
});

test('existing account is refused by default without password reset', async () => {
  let resetCalls = 0;
  const admin = {
    auth: {
      admin: {
        listUsers: async () => ({
          data: { users: [{ id: 'existing-user', email: 'artist-a@example.test' }] },
          error: null
        }),
        updateUserById: async () => { resetCalls += 1; }
      }
    }
  };
  await assert.rejects(
    runSeed({ env: validEnv(), clientFactory: async () => admin }),
    { code: 'ACCOUNT_EXISTS' }
  );
  assert.equal(resetCalls, 0);
});

test('seed source contains no password-reset operation', () => {
  const source = readFileSync(new URL('./seed.mjs', import.meta.url), 'utf8');
  assert.doesNotMatch(source, /updateUserById\s*\(/);
  assert.doesNotMatch(source, /SUPABASE_URL|SUPABASE_SERVICE_ROLE_KEY/);
});

test('role fixtures match the deployed role constraint', () => {
  const config = validateConfig(validEnv());
  assert.deepEqual(
    config.accounts.filter(account => account.role).map(account => account.role).sort(),
    ['admin', 'finance', 'moderator']
  );
  assert.equal(config.accounts.filter(account => account.artistStatus).length, 2);
});
