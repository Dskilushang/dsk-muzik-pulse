# DSK MUZIK PULSE

Plateforme de découverte, de promotion et de valorisation musicale.

## Infrastructure officielle

- Dépôt : `Dskilushang/dsk-muzik-pulse`
- Branche de travail : `main`
- Base officielle cible : Supabase PostgreSQL
- Authentification : Supabase Auth
- Fichiers audio et images : Supabase Storage (bucket privé `dsk-media`)
- Autorisations : Row Level Security (RLS)

Firebase Authentication et Cloud Firestore ont été retirés des pages applicatives migrées. Ne pas réintroduire Firebase comme base parallèle.

## Pages migrées vers Supabase

- `login.html` : inscription et connexion Supabase Auth
- `minha-conta.html` : profil artiste et œuvres personnelles
- `index.html` : catalogue public
- `artistas.html` : profils et discographies publiques
- `espace-admin.html` : authentification et contrôle du rôle administrateur
- `tableau-admin.html` : modération des profils et des œuvres
- `pagamento.html` : enregistrement de demandes de paiement en attente
- `divulgação.html` : téléversement audio/couverture dans Supabase Storage

## Installation des migrations

Les migrations sont dans `supabase/migrations/` et doivent être appliquées dans l'ordre :

1. `202612060001_initial_schema.sql`
2. `202612060002_storage_bucket.sql`

Le schéma n'est pas considéré comme installé tant que les migrations n'ont pas été exécutées avec succès dans le projet Supabase.

### Avec Supabase CLI

Depuis un environnement disposant du dépôt et de Supabase CLI :

```bash
supabase login
supabase link --project-ref kzjaonblcijfynimauti
supabase db push --dry-run
```

Vérifier le plan proposé, puis appliquer :

```bash
supabase db push
```

Ne jamais partager le mot de passe PostgreSQL, un token d'accès CLI ou une clé `service_role`.

### Premier compte administrateur

1. Créer d'abord le compte administrateur via `login.html`.
2. Dans Supabase SQL Editor, exécuter la commande ci-dessous en remplaçant l'adresse par celle du compte à autoriser :

```sql
insert into public.user_roles (user_id, role)
select id, 'admin'
from auth.users
where email = 'VOTRE-EMAIL-ADMIN'
on conflict (user_id, role) do nothing;
```

Cette attribution est volontairement réservée à une opération de confiance. Ne jamais donner le rôle admin depuis le navigateur.

## Limites et points non terminés

- La migration des anciens comptes et données Firebase n'est pas exécutée. Il faut sauvegarder/exporter les anciennes données avant toute suppression de l'ancien projet.
- Les migrations SQL sont versionnées mais leur application sur le projet Supabase distant doit encore être confirmée.
- Le bucket Storage privé nécessite l'application de la deuxième migration avant les téléversements.
- Les demandes de paiement sont enregistrées comme `pending`. Elles ne déclenchent pas automatiquement un abonnement et ne doivent être confirmées qu'après vérification réelle du paiement. Le flux sécurisé de validation financière reste à construire.
- Les pourboires, les commissions, la fiscalité et les reversements ne sont pas encore un système transactionnel opérationnel.
- Aucun test navigateur de bout en bout ni test de production n'a encore été exécuté.

## Sécurité

- La clé publishable peut être exposée dans le navigateur ; elle n'est pas un secret.
- Ne jamais exposer `service_role`, secrets API ou mot de passe PostgreSQL.
- Les tables et le stockage s'appuient sur RLS.
- Les confirmations de paiement et actions sensibles doivent être réalisées côté serveur ou par fonctions de confiance.
- Le stockage des médias est privé ; les pages créent des URL signées pour les œuvres autorisées.
