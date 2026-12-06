# DSK MUZIK PULSE — base Supabase officielle

Projet lié : `kzjaonblcijfynimauti`

## Configuration déjà versionnée

- `config.toml` : identifiant du projet Supabase pour la CLI.
- `migrations/202612060001_initial_schema.sql` : première proposition de schéma PostgreSQL, **non encore appliquée**.
- `assets/js/supabase-config.js` : URL et clé publique publishable.
- `assets/js/supabase-client.js` : initialise le client navigateur après chargement de Supabase JS v2.

## Préparer Supabase CLI sur un ordinateur

Dans le dossier du dépôt :

```bash
supabase login
supabase link --project-ref kzjaonblcijfynimauti
supabase db push --dry-run
```

Ne lance pas `supabase db push` tant que le SQL n'a pas été relu et validé. Le schéma initial est un brouillon à auditer, pas une migration certifiée pour la production.

## Chargement du client dans une page HTML

Dans le `<head>` ou avant le script applicatif, charger dans cet ordre :

```html
<script src="https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2"></script>
<script src="assets/js/supabase-config.js"></script>
<script src="assets/js/supabase-client.js"></script>
```

Le client est ensuite disponible dans `window.dskSupabase`.

## Sécurité

- La clé `publishable` peut être utilisée dans le navigateur.
- Ne jamais publier une clé `service_role`, un secret API ou le mot de passe PostgreSQL.
- Les règles RLS doivent être testées avant d'exposer les tables.
- Les paiements, confirmations de transactions et opérations administratives sensibles doivent passer par un backend de confiance.
- Ne supprime pas Firebase/Firestore ni les anciennes données avant sauvegarde, migration et tests de chaque parcours utilisateur.

## État

La configuration et le client partagé sont préparés. Les pages HTML ne sont pas encore basculées vers Supabase et le schéma n'a pas encore été appliqué au projet distant.
