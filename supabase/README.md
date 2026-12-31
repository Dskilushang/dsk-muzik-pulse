# DSK MUZIK PULSE — Supabase

## Environnements et précautions

- Projet Supabase distant : `kzjaonblcijfynimauti`, région `eu-central-1`, PostgreSQL 17.12.
- Configuration CLI locale : `project_id = "dsk-muzik-pulse-local"`.
- Ne pas relier la configuration locale au projet de production pour les essais.
- Ne pas lancer `supabase db push`, `supabase migration repair` ou un déploiement de fonctions sur la production sans revue explicite de la cible et du plan.
- Ne jamais rejouer les deux fichiers de bootstrap historiques sur la production.

## Registre des migrations — vérification du 31 décembre 2026

Le registre distant Supabase contient 15 migrations opérationnelles appliquées. Les fichiers de migration opérationnels correspondants sont suivis dans `supabase/migrations/`.

Les versions distantes comprennent les sept migrations de sécurité et de fondation enregistrées le 17 décembre, puis les migrations correctives du 30 et du 31 décembre :

- `20261230222043_retire_legacy_start_free_rpc.sql`
- `20261230222102_seed_subscription_plans.sql`
- `20261230222122_dsk_moderation_queue_and_indexes.sql`
- `20261230222313_harden_postgres_public_default_privileges.sql`
- `20261230223001_fail_closed_public_rls_ddl_guard.sql`
- `20261230223044_restore_browser_role_rpc_and_artist_trigger_guard.sql`
- `20261231032338_harden_staff_role_rpc_helpers.sql`
- `20261231033424_revoke_unbacked_client_tip_writes.sql`

Les deux fichiers suivants restent hors du registre distant :

- `202612060001_initial_schema.sql`
- `202612060002_storage_bucket.sql`

Ils constituent le bootstrap historique de reconstruction locale et ne prouvent pas l'origine exacte de chaque objet actuellement présent en production. Ne pas les enregistrer artificiellement comme appliqués et ne pas les exécuter sur la production.

## État observé de PostgreSQL

Contrôles directs effectués le 31 décembre 2026 :

| Contrôle | Résultat |
|---|---:|
| Tables publiques | 12 |
| Tables avec RLS | 12/12 |
| Contraintes non validées | 0 |
| Index invalides | 0 |
| Triggers applicatifs publics désactivés | 0 |
| Triggers applicatifs publics | 11 |
| Event triggers actifs | 7 |
| Bucket `dsk-media` public | Non |

Les tables `media_upload_attempts` et `payment_provider_events` sont des ajouts postérieurs au bootstrap initial. Les deux colonnes supplémentaires `request_key` et `plan_id` de `payment_transactions` proviennent de l'évolution du parcours de paiement.

### Droits et RLS

- RLS est activé sur les 12 tables publiques.
- `anon` et `authenticated` n'ont aucun privilège direct sur `user_roles` ni `payment_provider_events`.
- `tips` conserve le droit SELECT pour `authenticated`, sans droits d'écriture navigateur.
- `admin_audit_logs` a un droit SELECT pour `authenticated`, filtré par une politique RLS réservée aux rôles d'administration.
- Les plans actifs sont lisibles par `anon`.
- Les profils artistes non publiés ne sont pas visibles publiquement.
- L'accès direct à `user_roles` est refusé.

Les tests SQL précédents ont confirmé ces comportements pour le rôle anonyme et des contextes sans identité authentifiée. Ils ne remplacent pas le test d'isolation entre deux comptes Auth réels.

### Stockage

- Bucket `dsk-media` privé.
- Limite de taille : 50 MiB.
- Types autorisés : audio MPEG/WAV/MP4/AAC et images JPEG/PNG/WebP.
- Les politiques distantes actuelles sont plus strictes que les politiques historiques du bootstrap : elles contrôlent les tentatives d'upload, les chemins de fichiers, la propriété, les références aux médias et la visibilité des œuvres approuvées d'artistes publiés.
- Ne pas remplacer les politiques distantes par les anciennes définitions du bootstrap.

Le parcours applicatif attendu est : `register_media_upload`, téléversement Storage, puis `submit_media`. Le nettoyage physique automatisé des objets orphelins n'est pas encore validé de bout en bout.

## Edge Functions

Les deux fonctions actives sont configurées avec JWT obligatoire :

| Fonction | Version distante | Source |
|---|---:|---|
| `create-payment-request` | 3 | `supabase/functions/create-payment-request/index.ts` |
| `catalog-media` | 2 | `supabase/functions/catalog-media/index.ts` |

Les sources récupérées de Supabase ont été comparées aux fichiers GitHub et correspondent. La fonction `catalog-media` utilise une clé de service côté serveur pour produire des URL signées ; cette clé ne doit jamais être exposée au navigateur, au dépôt ou aux journaux.

Aucun webhook fournisseur de paiement n'est actuellement validé comme opérationnel.

## Paiements et abonnements

Plans actifs attendus :

- START : 2 500 Kz/mois.
- VIRAL : 15 000 Kz/mois.
- LENDA : 25 000 Kz/mois.

Les demandes de paiement restent en attente jusqu'à confirmation de confiance. `confirm_payment_manual` est réservé aux rôles admin/finance et `apply_payment_event` au rôle de service. Aucun paiement réel ne doit être utilisé pour les tests.

## Rôles staff

La table `user_roles` n'est pas accessible en écriture directe aux rôles navigateur. Aucun compte Auth n'était présent lors des contrôles précédents. Le premier compte administrateur doit être créé et vérifié via l'application avant qu'une opération de confiance ne lui attribue le rôle. Ne jamais attribuer le rôle admin depuis le frontend.

## GitHub Actions et tests

Le workflow `.github/workflows/phase1-validation.yml` valide les pushes sur `main` et les exécutions manuelles. Le run `52895530413` s'est terminé avec succès sur le commit `bbd71afdb29324d2c528be224a5edf0bf276c80f` : tests Node offline, démarrage Supabase local, replay des migrations, assertions SQL et vérification Deno des deux Edge Functions.

Le succès CI confirme la reconstruction et les tests locaux du dépôt. Il ne prouve pas à lui seul l'équivalence exacte du schéma de production avec le bootstrap, ni le bon fonctionnement de tous les parcours navigateur.

## Limites restant à valider

- Comparaison complète des définitions de production avec les migrations sources, en distinguant les évolutions intentionnelles des écarts accidentels.
- Tests navigateur de bout en bout.
- Tests d'isolation RLS avec au moins deux comptes Auth réels.
- Parcours upload, lecture, modération et suppression avec médias de test.
- Webhook fournisseur et confirmation de paiement.
- Nettoyage effectif des objets Storage orphelins.
- Sauvegarde et restauration testées.

Ne pas déclarer la plateforme entièrement prête pour la production avant ces validations.
