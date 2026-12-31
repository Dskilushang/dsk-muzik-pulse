# DSK MUZIK PULSE — Supabase

## Environnements

- Projet distant de production : `kzjaonblcijfynimauti` (région `eu-central-1`).
- Configuration CLI locale : `project_id = "dsk-muzik-pulse-local"`.
- Ne pas relier la configuration locale au projet de production pour les essais.
- Ne jamais lancer `supabase db push`, `supabase migration repair` ou un déploiement de fonctions sur la production sans revue explicite de la cible et du plan.

## Réconciliation de l'historique — état contrôlé le 31 décembre 2026

Après archivage des trois migrations historiques redondantes, le dépôt contient 16 fichiers SQL actifs dans `supabase/migrations/`. Le registre distant Supabase contient 14 versions.

### Versions enregistrées dans Supabase

Les sept versions historiques restaurées sont :

| Version distante | Fichier source |
|---|---|
| `20261217022813` | `20261217022813_dsk_security_privilege_baseline.sql` |
| `20261217023143` | `20261217023143_dsk_security_storage_audit.sql` |
| `20261217023305` | `20261217023305_dsk_payments_uploads.sql` |
| `20261217023332` | `20261217023332_dsk_private_role_helper.sql` |
| `20261217023348` | `20261217023348_dsk_private_storage_guard.sql` |
| `20261217023457` | `20261217023457_dsk_tips_policy_consolidation.sql` |
| `20261217023500` | `20261217023500_dsk_fk_indexes.sql` |

Les sept versions correctives suivantes sont également enregistrées :

- `20261230222043_retire_legacy_start_free_rpc.sql`
- `20261230222102_seed_subscription_plans.sql`
- `20261230222122_dsk_moderation_queue_and_indexes.sql`
- `20261230222313_harden_postgres_public_default_privileges.sql`
- `20261230223001_fail_closed_public_rls_ddl_guard.sql`
- `20261230223044_restore_browser_role_rpc_and_artist_trigger_guard.sql`
- `20261231032338_harden_staff_role_rpc_helpers.sql`

### Fichiers actifs présents dans GitHub mais absents du registre distant

- `202612060001_initial_schema.sql`
- `202612060002_storage_bucket.sql`

Ces deux fichiers sont explicitement annotés dans leur contenu comme brouillons de schéma initial, non appliqués à un projet Supabase. Ils servent actuellement de base à la reconstruction locale, mais leur version n'apparaît pas dans l'historique de production. Le fait que les objets correspondants existent aujourd'hui dans la base ne prouve pas que ces fichiers exacts ont été exécutés.

### Anciennes migrations retirées du chemin de replay

Les trois fichiers suivants ont été déplacés vers `supabase/archive/legacy-migrations/` parce que leurs fonctions et données sont reprises par les migrations actives plus récentes :

- `20261217210000_dsk_role_facade_and_artist_trigger.sql`
- `20261217211000_dsk_seed_subscription_plans.sql`
- `20261217212000_dsk_moderation_queue.sql`

Ils sont conservés pour audit historique et ne doivent pas être exécutés manuellement.

**État réel de la réconciliation : partiel.** L'audit en lecture seule a retrouvé dans la base les 12 tables publiques, le bucket privé `dsk-media`, la protection DDL RLS, les trois plans payants, la façade de rôles et la fonction de file de modération. La reconstruction locale depuis les migrations actives a réussi avant l'archivage, mais les premiers commits d'archivage ont révélé des tests qui dépendaient des anciens chemins. Les tests ont été repointés vers les migrations actives. Le workflow final doit confirmer la reconstruction après ces changements.

Ne pas lancer `supabase db push` vers la production et ne pas marquer arbitrairement les deux fichiers de bootstrap comme appliqués. Avant toute réparation d'historique, il faut établir que le schéma produit par les deux migrations de base correspond exactement à la base de production avant les migrations de durcissement. La migration initiale contient des créations de politiques qui peuvent échouer si elles sont rejouées sur un schéma déjà existant.

## Edge Functions

Les deux fonctions actuellement déployées et actives ont `verify_jwt = true` :

| Fonction | Version distante | Source suivie dans GitHub |
|---|---:|---|
| `create-payment-request` | 3 | `supabase/functions/create-payment-request/index.ts` |
| `catalog-media` | 2 | `supabase/functions/catalog-media/index.ts` |

La configuration CLI déclare les deux fonctions avec JWT obligatoire. La fonction `catalog-media` utilise la clé `service_role` côté serveur pour générer des URL signées limitées aux médias approuvés d'artistes publiés. Cette clé ne doit jamais être ajoutée au frontend, au dépôt ou aux journaux.

Aucun webhook de paiement ni fonction de nettoyage automatique des téléversements n'a été trouvé dans l'inventaire des fonctions actives.

## Stockage et téléversements

- Bucket `dsk-media` privé, limite de 50 MiB.
- Les politiques Storage limitent la lecture aux œuvres publiées/approuvées, au propriétaire et aux rôles autorisés.
- Le parcours fichier attendu est : `register_media_upload`, téléversement Storage, puis `submit_media`.
- En cas d'échec, `abandon_media_upload` marque la tentative ; le nettoyage physique des objets orphelins n'est pas automatisé par une Edge Function dédiée.

## Paiements et abonnements

- Les plans actifs attendus : START 2 500 Kz/mois, VIRAL 15 000 Kz/mois, LENDA 25 000 Kz/mois.
- Les demandes de paiement restent en attente jusqu'à confirmation contrôlée.
- `create-payment-request` utilise le JWT utilisateur et le RPC `create_payment_request`.
- `confirm_payment_manual` est réservé aux rôles admin/finance.
- `apply_payment_event` est réservé à `service_role`.
- Aucun paiement réel ne doit être utilisé pour les tests de validation.

## Rôles staff

La table `user_roles` est inaccessible en écriture directe aux rôles navigateur. Le contrôle distant effectué le 30 décembre ne trouvait aucun rôle attribué. Le premier compte administrateur doit être provisionné par une opération de confiance après création et vérification de son compte Auth. Ne jamais attribuer le rôle admin depuis le navigateur.

## Tests

Les tests présents couvrent des contrats statiques, la validation des cibles de test et la sécurité du seed. Ils ne constituent pas encore des tests navigateur ni une preuve complète de l'isolation RLS entre utilisateurs.

Le workflow `.github/workflows/phase1-validation.yml` valide les pushes sur `main`, exécute les tests offline, reconstruit la base Supabase locale depuis toutes les migrations et type-check les deux Edge Functions. Le workflow `52894870160` sur le commit `d0e2e723a5651eeaa6ce2235938b3f440d7c4497` a terminé avec succès : démarrage Supabase local, replay complet des migrations, assertions SQL, tests Node et vérification Deno des deux fonctions sont verts. Le workflow ne déclenche plus de validation sur une branche secondaire.

## Sécurité

- La clé publishable peut être exposée dans le navigateur ; elle n'est pas un secret.
- Ne jamais exposer `service_role`, les secrets Edge Function ou le mot de passe PostgreSQL.
- Les tables publiques ont RLS activé. Les privilèges SQL et les politiques RLS doivent être audités ensemble.
- Les alertes `SECURITY DEFINER` doivent être examinées fonction par fonction ; ne pas révoquer en bloc les fonctions nécessaires aux parcours applicatifs.


## Revalidation distante du 31 décembre 2026

- Le registre Supabase contient 15 migrations appliquées. Les 15 migrations opérationnelles correspondantes sont présentes dans `supabase/migrations/`.
- Les deux fichiers de bootstrap `202612060001_initial_schema.sql` et `202612060002_storage_bucket.sql` restent volontairement hors du registre distant : ils reconstruisent la base locale et ne doivent pas être rejoués sur la production.
- Comparaison des colonnes du schéma initial : 98 colonnes attendues retrouvées, aucune manquante ; deux colonnes supplémentaires dans `payment_transactions` (`request_key`, `plan_id`) sont issues de l'évolution paiement.
- Les 12 tables publiques ont RLS activé. `user_roles` et `payment_provider_events` n'ont ni policy ni privilège navigateur direct. Les séquences publiques ne sont pas accordées à `anon` ou `authenticated`.
- Test d'accès réel en rôle SQL : `anon` lit les trois plans actifs ; les profils non publiés ne sont pas visibles ; l'accès direct à `user_roles` est refusé. Le test de profil authentifié sans JWT utilisateur renvoie zéro ligne, ce qui est attendu.
- Les 10 alertes SECURITY DEFINER du Security Advisor sont des avertissements de fonctions exposées à `authenticated`. Leur inspection confirme un `search_path` vide, aucun accès `anon`, et des contrôles d'identité/rôle dans les fonctions concernées. Elles ne sont pas révoquées en bloc car elles servent les parcours d'inscription artiste, upload, modération et paiement.
- Les Edge Functions distantes `create-payment-request` (v3) et `catalog-media` (v2) ont `verify_jwt=true`. Leurs sources récupérées de Supabase correspondent aux fichiers suivis dans GitHub.
- Les plans distants sont START 2 500 Kz/mois, VIRAL 15 000 Kz/mois et LENDA 25 000 Kz/mois. Le bucket `dsk-media` est privé, limité à 50 MiB, avec les types audio/image attendus.

**Limites qui restent ouvertes :** le schéma distant n'a pas encore été comparé octet pour octet à un dump complet de production ; les tests navigateur et l'isolation RLS entre deux comptes réels ne sont pas exécutés ; aucun compte Auth ni média de test n'existe ; le webhook fournisseur et le nettoyage automatique des objets Storage orphelins ne sont pas déployés. Aucun paiement réel n'a été effectué. Ne pas déclarer la mise en production fonctionnelle complète avant ces validations.
