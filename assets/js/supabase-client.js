/* DSK MUZIK PULSE — client Supabase partagé.
 * Charger d'abord supabase-js v2 (UMD), puis ce fichier.
 * Le client utilise uniquement la clé publishable publique.
 */
(function () {
  "use strict";

  const config = window.DSK_SUPABASE_CONFIG;

  if (!config || !config.url || !config.publishableKey) {
    console.error("[DSK] Configuration Supabase absente.");
    return;
  }

  if (!window.supabase || typeof window.supabase.createClient !== "function") {
    console.error("[DSK] Supabase JS v2 n'est pas chargé.");
    return;
  }

  if (!window.dskSupabase) {
    window.dskSupabase = window.supabase.createClient(
      config.url,
      config.publishableKey,
      {
        auth: {
          persistSession: true,
          autoRefreshToken: true,
          detectSessionInUrl: true
        }
      }
    );
  }
})();
