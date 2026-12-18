# DSK MUZIK PULSE — Supabase

## Cible locale par défaut

Le fichier `config.toml` utilise l'identifiant local `dsk-muzik-pulse-local`.
Ne reliez pas ce dépôt au projet de production pour les essais. N'utilisez pas
`supabase db push`, `supabase functions deploy` ou `supabase link` dans cette
phase de correction.

Pour un environnement local jetable, utilisez uniquement les commandes locales
de démarrage et de réinitialisation de la base. Vérifiez la cible affichée par
la CLI avant toute commande qui pourrait contacter un projet distant.

## Historique distant observé — lecture seule

Le projet distant `kzjaonblcijfynimauti` présentait les sept versions suivantes
dans `supabase_migrations.schema_migrations` lors de la récupération des sources :

| Version distante | Fichier source restauré |
|---|---|
| `20261217022813` | `20261217022813_dsk_security_privilege_baseline.sql` |
| `20261217023143` | `20261217023143_dsk_security_storage_audit.sql` |
| `20261217023305` | `20261217023305_dsk_payments_uploads.sql` |
| `20261217023332` | `20261217023332_dsk_private_role_helper.sql` |
| `20261217023348` | `20261217023348_dsk_private_storage_guard.sql` |
| `20261217023457` | `20261217023457_dsk_tips_policy_consolidation.sql` |
| `20261217023500` | `20261217023500_dsk_fk_indexes.sql` |

Les textes de ces migrations ont été récupérés depuis `statements[1]` dans
l'historique distant. Ils n'ont pas été rejoués.

**Attention :** les deux migrations historiques `202612060001_initial_schema.sql`
et `202612060002_storage_bucket.sql` ne figuraient pas dans cet historique
distant lors du contrôle. Leur état d'application doit être réconcilié avant
toute synchronisation CLI distante. Ne pas lancer `supabase db push` en production.

Les migrations suivantes sont des propositions nouvelles, enregistrées
dans cette branche Git uniquement. Aucune n'a été exécutée sur Supabase :

- La migration historique `202612060002_storage_bucket.sql` contient désormais
  la définition fail-closed de `rls_auto_enable()` pour reconstruire localement
  l'event trigger qui manque aux deux premiers fichiers du dépôt.
- La migration `20261217210000_dsk_role_facade_and_artist_trigger.sql` remplace
  également la fonction fail-open déjà présente à distance. Elle conserve
  l'event trigger `ensure_rls` existant ou le crée s'il manque.
- `20261217210000_dsk_role_facade_and_artist_trigger.sql` : façade de rôles,
  trigger artiste et fonctions privilégiées utilisant `private.has_role`.
- `20261217211000_dsk_seed_subscription_plans.sql` : provisionnement contrôlé
  des trois plans payants.
- `20261217212000_dsk_moderation_queue.sql` : file de modération limitée à
  admin/moderator, sans élargir la lecture générale des profils artistes.



## Interfaces staff par rôle

- `tableau-admin.html` : admin complet ; le moderator n'y voit que la file des
  œuvres via `dsk_moderation_queue`. La file est exposée par une RPC
  SECURITY DEFINER limitée à admin/moderator, sans ouvrir la lecture générale
  des profils artistes non publiés.
- `finance.html` : réservé à finance/admin ; liste les transactions en attente
  et confirme manuellement via `confirm_payment_manual`. Le navigateur ne
  modifie jamais directement `payment_transactions`.
- `login.html` route les comptes admin/moderator vers la modération, finance
  vers l'interface finance, les artistes vers leur compte et les comptes sans
  rôle ni profil artiste vers l'accueil.

## Téléversement des médias

Le parcours navigateur doit respecter l'ordre suivant :

1. `register_media_upload(p_id, p_audio_path, p_cover_path)` ;
2. upload des objets dans le bucket privé `dsk-media` ;
3. `submit_media(p_attempt, p_title, p_genre)`.

Ne pas insérer directement dans `media_items` ni téléverser avant
l'enregistrement de la tentative. En cas d'échec, appeler
`abandon_media_upload(p_attempt)` puis tenter de supprimer les objets non
référencés. Le trigger de protection Storage interdit la suppression d'un objet
déjà référencé par une œuvre.

Aucune Edge Function `cleanup-media` n'était déployée lors du dernier contrôle.
Le nettoyage serveur des tentatives abandonnées n'est donc pas encore automatisé ;
la suppression côté navigateur reste une tentative de nettoyage, pas une preuve
qu'aucun objet orphelin ne subsiste.

## Fonction Edge

`create-payment-request` doit conserver `verify_jwt = true`.
La fonction utilise le JWT de l'utilisateur et la clé publique anon pour appeler
le RPC `create_payment_request`. Elle ne doit pas utiliser de clé
`service_role` pour ce parcours.

Le déploiement de la fonction distante reste une opération séparée, non réalisée
dans cette branche.

## Configuration frontend

Le fichier `assets/js/supabase-config.js` contient l'URL du projet et la clé
publique publishable. Les pages chargent ensuite `assets/js/supabase-client.js`.
Le client est disponible dans `window.dskSupabase`.

## Sécurité

- Le bucket `dsk-media` est privé.
- Les artistes ne peuvent pas approuver eux-mêmes leur profil.
- Les œuvres envoyées sont en attente de modération.
- Les demandes de paiement restent en attente ; elles n'activent pas un abonnement
  avant vérification du paiement.
- Aucun compte de test n'est créé par les migrations.
- Aucune clé secrète ou clé `service_role` ne doit être commitée.
