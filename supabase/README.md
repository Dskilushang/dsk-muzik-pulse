# DSK MUZIK PULSE — Supabase

Projet lié : `kzjaonblcijfynimauti`.

## Migrations versionnées

Appliquer dans cet ordre :

1. `migrations/202612060001_initial_schema.sql` — profils, œuvres, abonnements, paiements, rôles, RLS.
2. `migrations/202612060002_storage_bucket.sql` — bucket privé `dsk-media` et politiques d'accès aux médias approuvés.

Ces fichiers sont versionnés dans GitHub. Leur présence dans le dépôt ne prouve pas qu'ils ont été appliqués au projet distant.

## Supabase CLI

```bash
supabase login
supabase link --project-ref kzjaonblcijfynimauti
supabase db push --dry-run
```

Contrôler le plan du dry-run avant l'application :

```bash
supabase db push
```

Ne pas transmettre le mot de passe PostgreSQL, un token CLI ou une clé `service_role`.

## Premier administrateur

Après avoir créé le compte via l'inscription du site, exécuter dans Supabase SQL Editor en remplaçant l'adresse :

```sql
insert into public.user_roles (user_id, role)
select id, 'admin'
from auth.users
where email = 'VOTRE-EMAIL-ADMIN'
on conflict (user_id, role) do nothing;
```

## Configuration frontend

Le fichier `assets/js/supabase-config.js` contient l'URL du projet et la clé publique publishable.
Les pages chargent Supabase JS v2, puis :

- `assets/js/supabase-config.js`
- `assets/js/supabase-client.js`

Le client est disponible dans `window.dskSupabase`.

## Sécurité et limites

- Le bucket `dsk-media` est privé. Les pages utilisent des URL signées pour les médias approuvés.
- Les artistes peuvent modifier leurs informations de profil, mais pas approuver eux-mêmes leur profil.
- Les œuvres envoyées sont en attente de modération.
- Les demandes de paiement sont enregistrées en attente ; elles n'activent pas un abonnement automatiquement.
- La validation des paiements et les reversements nécessitent un flux serveur de confiance.
- La migration des anciens comptes et données Firebase n'a pas été exécutée.
