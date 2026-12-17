import { createClient } from 'npm:@supabase/supabase-js@2.120.1';

const env = (name: string): string => {
  const value = Deno.env.get(name);
  if (!value) throw new Error('Missing configuration');
  return value;
};

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Vary': 'Origin'
};

const json = (status: number, body: unknown) => new Response(JSON.stringify(body), {
  status,
  headers: { ...corsHeaders, 'Content-Type': 'application/json', 'Cache-Control': 'no-store' }
});

const isUuid = (value: unknown): value is string =>
  typeof value === 'string' &&
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);

const mapSqlError = (error: { code?: string } | null): [number, string] => {
  if (!error) return [500, 'Opération indisponible'];
  if (error.code === '42501') return [403, 'Accès refusé'];
  if (error.code === '23505') return [409, 'Conflit ou demande déjà utilisée'];
  if (error.code === '22023') return [422, 'Données invalides ou plan indisponible'];
  if (error.code === 'P0002') return [404, 'Élément introuvable'];
  return [500, 'Opération indisponible'];
};

Deno.serve(async (request: Request) => {
  if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers: corsHeaders });
  if (request.method !== 'POST') return json(405, { error: 'Méthode non autorisée' });

  try {
    const authorization = request.headers.get('authorization') || '';
    const match = /^Bearer\s+(.+)$/i.exec(authorization);
    const token = match?.[1]?.trim();
    if (!token) return json(401, { error: 'Authentification requise' });

    // Le client anon valide le JWT utilisateur : aucune clé service_role n'est nécessaire.
    const client = createClient(env('SUPABASE_URL'), env('SUPABASE_ANON_KEY'), {
      auth: { persistSession: false, autoRefreshToken: false },
      global: { headers: { Authorization: `Bearer ${token}` } }
    });
    const { data: identity, error: authError } = await client.auth.getUser(token);
    if (authError || !identity?.user) return json(401, { error: 'Authentification requise' });

    const raw = await request.text();
    if (new TextEncoder().encode(raw).byteLength > 16384) return json(413, { error: 'Charge trop importante' });

    let body: unknown;
    try { body = JSON.parse(raw); } catch { return json(400, { error: 'JSON invalide' }); }
    if (!body || typeof body !== 'object' || Array.isArray(body)) {
      return json(422, { error: 'Corps de requête invalide' });
    }

    const input = body as Record<string, unknown>;
    if (Object.keys(input).some(key => !['plan_code', 'provider', 'request_key'].includes(key))) {
      return json(422, { error: 'Champs non autorisés' });
    }
    if (typeof input.plan_code !== 'string' || !/^[a-z0-9_-]{1,32}$/.test(input.plan_code)) {
      return json(422, { error: 'Plan invalide' });
    }
    const providers = new Set(['unitel_money', 'afrimoney', 'bank_transfer']);
    if (typeof input.provider !== 'string' || !providers.has(input.provider) ||
        !isUuid(input.request_key)) {
      return json(422, { error: 'Méthode de paiement ou clé de demande invalide' });
    }

    const { data, error } = await client.rpc('create_payment_request', {
      p_plan_code: input.plan_code,
      p_provider: input.provider,
      p_request_key: input.request_key
    });
    if (error) {
      const [status, message] = mapSqlError(error);
      return json(status, { error: message });
    }
    if (!data || typeof data !== 'object' || Array.isArray(data) || !('id' in data)) {
      return json(500, { error: 'Réponse de paiement invalide' });
    }
    return json(200, { mode: 'pending', ...data });
  } catch (error) {
    console.error('[DSK] create-payment-request', error instanceof Error ? error.name : 'error');
    return json(500, { error: 'Service indisponible' });
  }
});
