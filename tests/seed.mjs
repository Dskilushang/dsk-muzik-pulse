import { pathToFileURL } from 'node:url';
import { ACCOUNTS, E2EError, validateConfig } from './e2e-target.mjs';

const authOptions = {
  auth: { persistSession: false, autoRefreshToken: false }
};

const fail = (code, message) => { throw new E2EError(code, message); };

function unwrap(result, label) {
  if (result?.error) {
    throw new Error(`${label}: ${result.error.message || String(result.error)}`);
  }
  return result?.data;
}

async function findUserByEmail(admin, email) {
  for (let page = 1; ; page += 1) {
    const data = unwrap(
      await admin.auth.admin.listUsers({ page, perPage: 200 }),
      'auth.admin.listUsers'
    );
    const users = Array.isArray(data?.users) ? data.users : [];
    const match = users.find(user => user.email?.toLowerCase() === email);
    if (match) return match;
    if (users.length < 200) return null;
  }
}

function runMarker(runId, accountKey) {
  return {
    dsk_e2e: true,
    dsk_e2e_run_id: runId,
    dsk_e2e_account: accountKey
  };
}

async function verifyPasswordWorks(clientFactory, config, account, expectedUserId) {
  const client = await clientFactory(config.apiUrl, config.publishableKey, authOptions);
  const signedIn = unwrap(
    await client.auth.signInWithPassword({ email: account.email, password: account.password }),
    `signInWithPassword(${account.key})`
  );
  if (signedIn?.user?.id !== expectedUserId) {
    fail('AUTH_ID_MISMATCH', `L'identité Auth ne correspond pas pour ${account.key}`);
  }
  const current = unwrap(await client.auth.getUser(), `auth.getUser(${account.key})`);
  if (current?.user?.id !== expectedUserId) {
    fail('AUTH_SESSION_MISMATCH', `La session Auth ne correspond pas pour ${account.key}`);
  }
  unwrap(await client.auth.signOut(), `auth.signOut(${account.key})`);
}

async function provisionAuthUser(admin, clientFactory, config, account) {
  let user = await findUserByEmail(admin, account.email);

  if (user) {
    if (!config.reuseExisting) {
      fail('ACCOUNT_EXISTS', `Compte existant refusé : ${account.email}`);
    }
    const metadata = user.app_metadata || {};
    if (metadata.dsk_e2e !== true ||
        metadata.dsk_e2e_run_id !== config.runId ||
        metadata.dsk_e2e_account !== account.key) {
      fail('UNOWNED_ACCOUNT', `Compte existant non marqué pour ce run : ${account.email}`);
    }
  } else {
    const created = unwrap(
      await admin.auth.admin.createUser({
        email: account.email,
        password: account.password,
        email_confirm: true,
        app_metadata: runMarker(config.runId, account.key)
      }),
      `auth.admin.createUser(${account.key})`
    );
    user = created?.user;
    if (!user?.id) fail('AUTH_CREATE_FAILED', `Supabase n'a pas retourné l'UUID pour ${account.key}`);
  }

  // Vérifie le mot de passe fourni ; ne réinitialise jamais un compte existant.
  await verifyPasswordWorks(clientFactory, config, account, user.id);
  return user;
}

async function ensureRole(admin, user, account) {
  const rows = unwrap(
    await admin.from('user_roles').select('role').eq('user_id', user.id),
    `user_roles.select(${account.key})`
  ) || [];
  const roles = rows.map(row => row.role);

  if (account.role === null) {
    if (roles.length) {
      fail('UNEXPECTED_ROLE', `Le compte ${account.key} ne doit avoir aucun rôle applicatif`);
    }
    return;
  }

  if (roles.some(role => role !== account.role) || roles.length > 1) {
    fail('UNEXPECTED_ROLE', `Rôle inattendu pour ${account.key} : ${roles.join(', ')}`);
  }
  if (!roles.includes(account.role)) {
    unwrap(
      await admin.from('user_roles').insert({ user_id: user.id, role: account.role }),
      `user_roles.insert(${account.key})`
    );
  }

  const verified = unwrap(
    await admin.from('user_roles').select('role').eq('user_id', user.id),
    `user_roles.verify(${account.key})`
  ) || [];
  if (verified.length !== 1 || verified[0].role !== account.role) {
    fail('ROLE_MISMATCH', `Le rôle de ${account.key} n'a pas été confirmé`);
  }
}

async function ensureUserProfile(admin, account, user) {
  const existing = unwrap(
    await admin.from('user_profiles')
      .select('user_id,display_name,email,preferred_language')
      .eq('user_id', user.id)
      .maybeSingle(),
    `user_profiles.select(${account.key})`
  );
  const expectedName = `E2E ${account.key}`;

  if (existing) {
    if (existing.display_name !== expectedName ||
        existing.email?.toLowerCase() !== account.email ||
        existing.preferred_language !== 'fr') {
      fail('PROFILE_CONFLICT', `Le profil existant de ${account.key} ne correspond pas au run`);
    }
    return;
  }

  unwrap(
    await admin.from('user_profiles').insert({
      user_id: user.id,
      display_name: expectedName,
      email: account.email,
      preferred_language: 'fr'
    }),
    `user_profiles.insert(${account.key})`
  );
}

async function ensureArtistProfile(admin, config, account, user) {
  if (!account.artistStatus) return null;

  const slug = `e2e-${config.runId}-${account.key.toLowerCase()}`;
  const existing = unwrap(
    await admin.from('artist_profiles')
      .select('id,slug,publication_status,artist_name')
      .eq('user_id', user.id)
      .maybeSingle(),
    `artist_profiles.select(${account.key})`
  );

  if (existing) {
    if (existing.slug !== slug ||
        existing.publication_status !== account.artistStatus ||
        existing.artist_name !== `E2E ${account.key}`) {
      fail('ARTIST_PROFILE_CONFLICT', `Le profil artiste existant de ${account.key} ne correspond pas au run`);
    }
    return existing.id;
  }

  const created = unwrap(
    await admin.from('artist_profiles').insert({
      user_id: user.id,
      artist_name: `E2E ${account.key}`,
      slug,
      publication_status: account.artistStatus
    }).select('id').single(),
    `artist_profiles.insert(${account.key})`
  );
  if (!created?.id) fail('ARTIST_PROFILE_CREATE_FAILED', `UUID artiste absent pour ${account.key}`);
  return created.id;
}

export async function runSeed({ env = process.env, clientFactory } = {}) {
  // Toute la validation anti-production se déroule avant import SDK, création
  // de client ou accès réseau.
  const config = validateConfig(env);
  const factory = clientFactory ?? (async (...args) => {
    const { createClient } = await import('@supabase/supabase-js');
    return createClient(...args);
  });

  const admin = await factory(config.apiUrl, config.serviceKey, authOptions);
  const result = {
    target: config.mode,
    projectRef: config.projectRef,
    runId: config.runId,
    accounts: {}
  };

  try {
    for (const account of config.accounts) {
      const user = await provisionAuthUser(admin, factory, config, account);
      await ensureRole(admin, user, account);
      await ensureUserProfile(admin, account, user);
      const artistProfileId = await ensureArtistProfile(admin, config, account, user);
      result.accounts[account.key] = {
        userId: user.id,
        role: account.role,
        artistProfileId
      };
    }
  } catch (error) {
    // Un seed interrompu peut avoir créé des identités avant l'échec.
    // Joindre l'état partiel permet de les inventorier sans nettoyage automatique.
    if (error && typeof error === 'object') error.partialResult = result;
    throw error;
  }

  // Aucun mot de passe, aucune clé et aucune donnée sensible dans le résultat.
  return result;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  runSeed()
    .then(result => console.log(JSON.stringify(result, null, 2)))
    .catch(error => {
      console.error(`[E2E] ${error.code || 'SEED_FAILED'}: ${error.message}`);
      if (error.partialResult) {
        console.error('[E2E] Comptes traités avant interruption :');
        console.error(JSON.stringify(error.partialResult, null, 2));
      }
      process.exitCode = 1;
    });
}
