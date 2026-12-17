import { createClient } from 'npm:@supabase/supabase-js@2.120.1';

const env = (name: string) => {
  const value = Deno.env.get(name);
  if (!value) throw new Error('Missing configuration');
  return value;
};

const headers = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Vary': 'Origin'
};

const json = (status: number, body: unknown) => new Response(JSON.stringify(body), {
  status,
  headers: { ...headers, 'Content-Type': 'application/json', 'Cache-Control': 'no-store' }
});

const serviceClient = () => createClient(env('SUPABASE_URL'), env('SUPABASE_SERVICE_ROLE_KEY'), {
  auth: { persistSession: false, autoRefreshToken: false }
});

const userClient = (token: string) => createClient(env('SUPABASE_URL'), env('SUPABASE_ANON_KEY'), {
  auth: { persistSession: false, autoRefreshToken: false },
  global: { headers: { Authorization: 'Bearer ' + token } }
});

const sqlError = (error: { code?: string } | null): [number, string] | null => {
  if (!error) return null;
  if (error.code === '42501') return [403, 'Accès refusé'];
  if (error.code === '23505') return [409, 'Conflit ou demande déjà utilisée'];
  if (error.code === '22023') return [422, 'Données invalides ou plan indisponible'];
  if (error.code === 'P0002') return [404, 'Élément introuvable'];
  return [500, 'Opération indisponible'];
};

Deno.serve(async (request: Request) => {
  if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers });
  if (request.method !== 'POST') return json(405, { error: 'Méthode non autorisée' });

  try {
    const authorization = request.headers.get('authorization') || '';
    if (!authorization.startsWith('Bearer ')) return json(401, { error: 'Authentification requise' });
    const token = authorization.slice(7).trim();

    const { data: identity, error: authError } = await serviceClient().auth.getUser(token);
    if (authError || !identity?.user) return json(401, { error: 'Authentification requise' });

    const raw = await request.text();
    if (new TextEncoder().encode(raw).length > 16384) return json(413, { error: 'Charge trop importante' });

    let body: unknown;
    try { body = JSON.parse(raw); } catch { return json(400, { error: 'JSON invalide' }); }

    if (!body || typeof body !== 'object' || Array.isArray(body)) {
      return json(422, { error: 'Corps de requête invalide' });
    }

    const input = body as Record<string, unknown>;
    if (Object.keys(input).some((key) => !['plan_code', 'provider', 'request_key'].includes(key))) {
      return json(422, { error: 'Champs non autorisés' });
    }

    if (typeof input.plan_code !== 'string' || !/^[a-z0-9_-]{1,32}$/.test(input.plan_code)) {
      return json(422, { error: 'Plan invalide' });
    }

    const providers = ['unitel_money', 'afrimoney', 'bank_transfer'];
    const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
    if (typeof input.provider !== 'string' || !providers.includes(input.provider) ||
        typeof input.request_key !== 'string' || !uuid.test(input.request_key)) {
      return json(422, { error: 'Méthode de paiement ou clé de demande invalide' });
    }

    // START est payant comme VIRAL et LENDA : aucun parcours gratuit côté serveur.
    // Le RPC lit le tarif actif depuis subscription_plans et fige le montant en transaction.
    const client = userClient(token);
    const { data, error } = await client.rpc('create_payment_request', {
      p_plan_code: input.plan_code,
      p_provider: input.provider,
      p_request_key: input.request_key
    });

    if (error) {
      const mapped = sqlError(error);
      return json(mapped ? mapped[0] : 500, { error: mapped ? mapped[1] : 'Opération indisponible' });
    }

    return json(200, { mode: 'pending', ...data });
  } catch (error) {
    console.error('[DSK] create-payment-request', error instanceof Error ? error.name : 'error');
    return json(500, { error: 'Service indisponible' });
  }
});
