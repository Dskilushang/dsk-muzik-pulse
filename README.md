# DSK MUZIK PULSE

Plateforme de découverte, de promotion et de valorisation musicale.

## Infrastructure officielle

- Dépôt : `Dskilushang/dsk-muzik-pulse`
- Branche principale : `main`
- Base distante : Supabase PostgreSQL 17, projet `kzjaonblcijfynimauti`, région `eu-central-1`
- Authentification : Supabase Auth
- Médias : Supabase Storage, bucket privé `dsk-media`
- Autorisations : privilèges PostgreSQL et Row Level Security (RLS)

Firebase Authentication et Cloud Firestore ne doivent pas être réintroduits comme bases parallèles.

## Pages applicatives migrées

- `login.html` : inscription et connexion Supabase Auth
- `minha-conta.html` : profil artiste et œuvres personnelles
- `index.html` : catalogue public
- `artistas.html` : profils et discographies publiques
- `espace-admin.html` : authentification et contrôle du rôle administrateur
- `tableau-admin.html` : modération des profils et des œuvres
- `pagamento.html` : demandes de paiement en attente
- `divulgação.html` : téléversement audio et couverture dans Supabase Storage

## État de la base distante — 31 décembre 2026

Le projet Supabase est actif. Son registre contient 15 migrations opérationnelles appliquées. Les 12 tables publiques ont RLS activé. Le bucket `dsk-media` existe et reste privé.

Les fichiers `supabase/migrations/202612060001_initial_schema.sql` et `202612060002_storage_bucket.sql` sont des fichiers de bootstrap historiques utilisés pour la reconstruction locale. Ils ne figurent pas dans le registre distant et ne doivent pas être rejoués sur la production.

Consulter [la documentation technique Supabase](supabase/README.md) pour le détail de la réconciliation, des contrôles et des limites encore ouvertes.

## Règles de déploiement

- Ne pas lancer `supabase db push` sur la production sans revue explicite de la cible et du plan.
- Ne pas utiliser `supabase migration repair` pour faire correspondre artificiellement l'historique.
- Ne jamais rejouer les deux fichiers de bootstrap sur la production.
- Ne jamais exposer la clé `service_role`, les secrets Edge Functions, un token CLI ou le mot de passe PostgreSQL.
- La clé publishable peut être utilisée dans le navigateur ; elle n'est pas un secret.

## Paiements et rôles

Les demandes de paiement restent en attente jusqu'à une confirmation de confiance. Aucun paiement réel ne doit être utilisé pour les tests. Les confirmations sensibles sont réservées aux fonctions serveur ou aux rôles autorisés.

La table `user_roles` ne doit pas être modifiable depuis le navigateur. Le premier compte administrateur doit d'abord être créé et vérifié via l'application, puis recevoir son rôle par une opération de confiance. Ne jamais attribuer le rôle admin depuis le frontend.

## Validation et limites

Le workflow GitHub Actions `Phase 1 — local validation` a terminé avec succès sur le commit de validation de `main` : tests Node, démarrage Supabase local, replay des migrations de test, assertions SQL et vérification Deno des deux Edge Functions.

Ce succès CI ne constitue pas une validation complète de production. Restent notamment à réaliser :
- les tests navigateur de bout en bout ;
- les tests d'isolation RLS avec au moins deux comptes Auth distincts ;
- les tests réels du parcours d'upload et de modération avec des médias de test ;
- l'intégration et la validation d'un webhook fournisseur de paiement ;
- le test du nettoyage des objets Storage orphelins.

Aucun paiement réel ne doit être effectué pendant la validation.
