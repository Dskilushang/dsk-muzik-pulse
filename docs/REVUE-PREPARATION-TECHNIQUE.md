# Revue de préparation technique avant implémentation

Date : 17 décembre 2026  
Dépôt : `Dskilushang/dsk-muzik-pulse`  
Base de comparaison : `main` — `5a5e4c2d744b334764bbddba720443f101604cf1`  
Branche de travail : `audit/pre-implementation-readiness`

## 1. Portée et limites

Cette revue est une inspection statique du dépôt GitHub. Elle ne constitue ni un audit de la base Supabase distante, ni un test navigateur, ni une validation de sécurité en production.

Aucune migration SQL n'a été exécutée. Aucune donnée Supabase n'a été lue ou modifiée. Aucune page applicative, Edge Function ou configuration de production n'a été changée.

## 2. État GitHub vérifié

- `main` est restée à `5a5e4c2d744b334764bbddba720443f101604cf1` pendant cette revue.
- PR #1 est ouverte, en brouillon et non fusionnée. Elle ne doit pas être considérée comme une implémentation du paiement START.
- PR #2 est ouverte, en brouillon et non fusionnée. Elle contient le document de conception dynamique, pas le code correspondant.
- La comparaison de `main` avec la branche PR #2 indique 8 commits en avance, 0 en retard, avec un seul fichier ajouté : `docs/CONCEPTION-GESTION-DYNAMIQUE-TARIFS.md`.
- Le dépôt README précise que l'application des migrations au projet Supabase distant n'est pas confirmée.

## 3. Constats techniques vérifiés

### 3.1 Paiements et abonnements

Dans `pagamento.html` sur `main` :

- START est encore codé comme gratuit avec un montant nul et le bouton de paiement désactivé.
- VIRAL et LENDA affichent encore respectivement 25 000 Kz et 40 000 Kz.
- Le navigateur insère directement une ligne dans `payment_transactions` avec le montant transmis par le client.
- La ligne est créée en statut `pending`, ce qui ne confirme pas le paiement et ne doit pas activer un abonnement.

Conséquence : le montant envoyé par le navigateur ne doit jamais devenir la source de vérité financière. Le serveur doit déterminer le tarif applicable depuis une version tarifaire active, créer la demande et vérifier la confirmation auprès du prestataire avant toute activation.

### 3.2 Schéma SQL initial

La migration `202612060001_initial_schema.sql` contient les tables de base : profils, artistes, médias, plans, abonnements, transactions, pourboires, campagnes, rôles et journaux administratifs.

Limites visibles dans cette migration :

- `subscription_plans` contient un prix courant, mais aucune version tarifaire immuable ni historique d'effet.
- `subscriptions` référence un plan, mais ne fige pas explicitement le prix, la devise et les conditions de la période payée.
- Il n'y a pas de structure dédiée aux notifications de renouvellement et à leur preuve d'envoi.
- Il n'y a pas de tables dédiées aux contrats artistes, versions signées, validations et historique de signature.
- `media_items` limite actuellement `media_type` à `audio` et `video`; la conception vise aussi podcasts, épisodes, émissions et autres contenus multimédias.
- Il n'y a pas de registre structuré des titulaires, licences, territoires, usages autorisés et contestations de droits.
- Il n'y a pas de quotas configurables par formule ni de suivi de stockage/transcodage par artiste.
- Il n'y a pas de grand livre de revenus artistes, de calcul de répartition versionné ou de registre de versements.

Ces éléments sont des écarts entre le schéma actuel et la conception cible. Ils ne doivent pas être ajoutés tous dans une migration unique sans conception détaillée et tests RLS.

### 3.3 RLS et fonctions

La migration active RLS sur les tables créées et définit des politiques de lecture/écriture. Elle expose aussi `public.has_role(text)`, fonction `SECURITY DEFINER`, exécutable par `anon` et `authenticated`.

Cette fonction doit faire l'objet d'une revue dédiée : contrôle explicite de l'identité appelante, droits d'exécution, schéma d'exposition et nécessité réelle de `SECURITY DEFINER`. Ne pas modifier cette fonction sans tests négatifs et positifs des rôles.

La politique d'insertion des transactions autorise un utilisateur authentifié à soumettre une transaction en attente avec un montant supérieur à zéro. Elle ne prouve pas que le montant correspond au prix du plan. Ce contrôle doit être déplacé dans une fonction serveur de confiance.

### 3.4 Stockage et dépôts médias

La migration Storage crée un bucket privé `dsk-media`, avec une limite actuelle de 50 Mo et une liste MIME limitée. Les politiques contrôlent le dossier utilisateur et l'accès aux médias référencés comme approuvés ou appartenant à l'utilisateur.

La page `divulgação.html` téléverse d'abord le fichier, puis insère ses métadonnées dans `media_items`. Si l'insertion échoue après le téléversement, le fichier peut rester orphelin. Le flux doit prévoir un nettoyage fiable et une reprise contrôlée.

La validation du type MIME côté navigateur n'est pas suffisante pour garantir le type réel d'un fichier. Le contrôle serveur doit vérifier le contenu, les limites, les formats et les éventuels doublons avant approbation/publication.

La conception propose des limites provisoires plus larges pour certains médias ; elles ne sont pas encore des paramètres approuvés. Il faut mesurer les capacités, coûts et contraintes du projet avant de les fixer.

## 4. Ordre de travail recommandé

### Phase 0 — État distant et sécurité en lecture seule

1. Confirmer l'état réel des migrations dans le projet Supabase cible.
2. Inventorier les tables, fonctions, triggers, grants, politiques RLS et objets Storage réellement présents.
3. Comparer cet état distant aux deux migrations versionnées.
4. Exécuter les vérifications de sécurité et tests d'accès sans modifier les données.
5. Produire un rapport d'écarts avec preuve pour chaque constat.

Aucune migration ne doit être appliquée tant que cette phase n'est pas terminée et que les divergences ne sont pas comprises.

### Phase 1 — Paiement et abonnements, priorité fonctionnelle

1. Définir les versions tarifaires START 2 500 Kz/mois, VIRAL 15 000 Kz/mois et LENDA 25 000 Kz/mois.
2. Définir le montant en unité mineure et faire confirmer la convention du prestataire de paiement avant conversion.
3. Figer le prix et la devise de chaque période d'abonnement.
4. Déplacer la création des demandes de paiement dans un traitement serveur de confiance.
5. Vérifier les confirmations côté serveur, avec idempotence, référence fournisseur unique et journal d'audit.
6. Gérer activation, renouvellement, échec, expiration, résiliation et remboursement.
7. Implémenter le préavis de renouvellement configurable, avec preuve d'envoi ; si le préavis n'est pas respecté, ne pas appliquer silencieusement le nouveau prix.
8. Tester les scénarios de fraude, montant falsifié, répétition de webhook, paiement échoué et notification tardive.

### Phase 2 — Contrat et espace artiste

1. Créer le dépôt privé des contrats et des versions signées.
2. Verrouiller dépôt public et monétisation tant que le contrat n'est pas reçu et approuvé.
3. Ajouter le suivi du statut, les demandes de correction, la validation et l'historique non destructif.
4. Permettre à l'artiste de télécharger sa copie validée.

### Phase 3 — Dépôt et modération multimédia

1. Étendre le modèle de contenu avec types et métadonnées contrôlés.
2. Séparer quarantaine, validation, transcodage et publication.
3. Ajouter les contrôles serveur de fichiers, les limites administrables et le nettoyage des fichiers orphelins.
4. Ajouter les déclarations et preuves de droits avant approbation.
5. Conserver une séparation entre modération éditoriale et validation juridique des droits.

### Phase 4 — Revenus et distribution

1. Définir les règles contractuelles de partage avant toute rémunération.
2. Construire un registre financier immuable avec écritures d'ajustement.
3. Rapprocher encaissements, frais, taxes, remboursements et versements.
4. Activer progressivement ventes, publicité et rémunération liée aux écoutes uniquement après validation juridique, comptable et opérationnelle.

## 5. Critères d'acceptation avant toute mise en production

- Les migrations locales et distantes sont comparées et leur état est documenté.
- Aucun rôle non autorisé ne peut lire ou modifier les données d'un autre artiste.
- Un artiste ne peut pas s'attribuer un rôle, approuver son œuvre ou modifier son statut financier.
- Un client ne peut pas choisir librement le montant d'une transaction.
- Un paiement en attente, échoué ou non vérifié ne crée jamais un abonnement actif.
- Les événements de paiement répétés ne créent pas de doubles activations.
- Les œuvres non approuvées et les contrats restent privés.
- Les fichiers incomplets, invalides ou orphelins sont détectés et traités.
- Les journaux permettent de reconstituer les décisions administratives et financières.
- Les tests sont réalisés dans un environnement de test avant tout changement de production.

## 6. Décisions et exclusions conservées

- Supabase reste l'unique base officielle cible ; ne pas réintroduire Firebase/Firestore en parallèle.
- Ne pas supprimer les anciens comptes ou données Firebase avant sauvegarde, rapprochement et validation explicite.
- Ne pas appliquer de SQL, modifier le projet Supabase distant, déployer une Edge Function ou changer les secrets sans autorisation explicite.
- Ne pas modifier `main` ni fusionner PR #1 ou PR #2 sans accord explicite.
- Les tarifs de référence restent START 2 500 Kz/mois, VIRAL 15 000 Kz/mois et LENDA 25 000 Kz/mois.
- Les pourcentages de commission, quotas chiffrés, droits de téléchargement et modalités de rémunération restent à définir ; ne pas inventer ces paramètres.

## 7. Conclusion

La prochaine tâche technique sûre est la Phase 0 : un audit comparatif en lecture seule du projet Supabase distant et des migrations versionnées, suivi d'un rapport de sécurité RLS/Storage. La Phase 1 ne doit commencer qu'après confirmation de l'état réel du schéma et résolution des écarts critiques.

Ce document est une feuille de route d'implémentation. Il ne certifie pas que les fonctions décrites existent déjà et ne constitue pas une validation de production.


## 8. Résultats de la vérification distante Supabase — lecture seule

Projet contrôlé : `kzjaonblcijfynimauti` (`DSK-MUZIK-PULSE`).  
État retourné : `ACTIVE_HEALTHY`. PostgreSQL 17.12.0.002.

### 8.1 Historique et dérive du dépôt

Le registre Supabase retourne sept migrations appliquées, toutes enregistrées le 17 décembre 2026 :

- `20261217022813` — `202612170001_dsk_security_privilege_baseline`
- `20261217023143` — `202612170002_dsk_security_storage_audit`
- `20261217023305` — `202612170003_dsk_payments_uploads`
- `20261217023332` — `202612170004_dsk_private_role_helper`
- `20261217023348` — `202612170005_dsk_private_storage_guard`
- `20261217023457` — `202612170006_dsk_tips_policy_consolidation`
- `20261217023500` — `202612170007_dsk_fk_indexes`

Ces sept migrations ne sont pas présentes dans l'arborescence `main` vérifiée, qui contient seulement les deux migrations initiales du 6 décembre. Le schéma distant est donc plus avancé que le dépôt versionné. Il faut récupérer et versionner le contenu exact des migrations appliquées avant toute nouvelle migration ; ne pas reconstruire leur contenu de mémoire et ne pas rejouer les migrations initiales.

### 8.2 État des données et tables

L'inventaire distant confirme RLS activé sur les tables publiques observées. Les tables métier inspectées retournent zéro ligne, notamment les profils, médias, plans, abonnements et transactions. Cette observation ne prouve pas l'absence de comptes Auth ou de fichiers Storage ; ces éléments doivent être inventoriés séparément.

Des tables supplémentaires existent, dont `media_upload_attempts` et `payment_provider_events`, absentes du schéma initial versionné sur `main`.

### 8.3 Storage

Le bucket `dsk-media` existe et est privé. Sa limite est de 52 428 800 octets (50 Mio). Les MIME autorisés observés sont audio MPEG/WAV/MP4/AAC et images JPEG/PNG/WebP. La politique distante de lecture publique ne rend accessibles que les médias approuvés d'artistes publiés ; les propriétaires et rôles de modération ont des règles séparées.

Les politiques Storage utilisent des fonctions de validation de chemin et de référence média. Elles sont plus avancées que la migration Storage actuelle de `main`. Il faut récupérer leur migration source avant d'y toucher.

### 8.4 Fonctions de paiement et écart bloquant

Deux Edge Functions sont actives : `create-payment-request` et `catalog-media`, toutes deux avec JWT requis. Aucun webhook de paiement ni fonction de nettoyage n'apparaît dans l'inventaire actuel des Edge Functions.

Le code distant de `create-payment-request` vérifie l'identité du jeton et utilise le RPC `create_payment_request` pour les plans payants. Le montant est alors lu dans `subscription_plans`, ce qui est le bon principe de source de vérité serveur.

Mais cette Edge Function traite encore explicitement le code `start` comme gratuit en appelant `activate_free_plan()`. La fonction SQL `activate_free_plan()` ne trouve START que si `price_minor=0`. Cela contredit la décision métier START payant à 2 500 Kz/mois. Le parcours START payant n'est donc pas opérationnel.

Autre incompatibilité : la page `pagamento.html` sur `main` tente d'insérer directement une transaction depuis le navigateur. Or les privilèges distants observés ne donnent pas `INSERT` sur `payment_transactions` à `authenticated`, et la politique d'insertion correspondante n'apparaît pas dans l'inventaire des politiques. Cette page risque donc d'échouer à l'enregistrement. Elle doit appeler l'Edge Function de création de demande au lieu d'écrire directement dans la table.

Enfin, l'inventaire distant montre zéro ligne dans `subscription_plans`. La fonction de création de demande payante ne peut donc pas sélectionner de plan actif tant que les plans ne sont pas configurés. Aucun plan ni tarif n'a été inséré pendant cette revue.

### 8.5 Avertissements de sécurité Supabase

Le contrôle Supabase signale neuf fonctions `SECURITY DEFINER` du schéma public exécutables par `authenticated`. Les corps de fonctions examinés contiennent des contrôles `auth.uid()` et, pour les opérations sensibles, des vérifications de rôle explicites. L'avertissement du linter n'est donc pas, à lui seul, la preuve d'une exploitation possible. Il reste nécessaire de tester les appels avec les rôles anon, artiste, moderator, finance et admin, puis de réduire l'exposition des fonctions qui n'ont pas besoin d'être appelées par le client.

Deux tables ont RLS activé sans politique : `user_roles` et `payment_provider_events`. Cela peut être volontaire pour des tables internes accessibles uniquement par des fonctions privilégiées ; il faut confirmer les chemins d'accès prévus et tester qu'aucun accès client n'est requis.

La fonction `private.has_role(text)` est utilisée par les politiques distantes et a un `search_path` vide. La fonction `public.has_role(text)` existe aussi avec des privilèges plus restreints. La revue des appels et dépendances doit confirmer qu'aucune ancienne référence à l'helper public n'affaiblit le modèle d'autorisation.

### 8.6 Priorités corrigées après l'audit distant

1. Récupérer les sept migrations réellement appliquées et les associer à leurs commits/fichiers sources d'origine.
2. Comparer précisément chaque objet distant aux migrations de `main` ; identifier les changements manuels éventuels.
3. Tester la matrice RLS et les fonctions privilégiées sans mutation de données.
4. Corriger le parcours de paiement dans une branche dédiée : page cliente → Edge Function → RPC serveur ; aucune insertion directe depuis le navigateur.
5. Rendre START payant dans la logique serveur et vérifier les tarifs depuis la table de plans, sans activer le paiement réel avant confirmation du prestataire et de la convention d'unité mineure.
6. Définir comment les plans sont provisionnés et versionnés ; actuellement aucune ligne de plan n'est présente.
7. Ne modifier ni le schéma distant, ni les Edge Functions déployées, ni `main` tant que le dossier de dérive et les tests de sécurité ne sont pas approuvés.

Ces résultats proviennent d'appels de lecture uniquement. Aucune donnée, migration, politique, fonction ou configuration distante n'a été modifiée.


## 9. Complément — vérifications RLS, privilèges, Storage et triggers

### 9.1 Matrice d'exposition observée

- Les 12 tables du schéma public inventoriées ont RLS activé.
- `anon` ne possède que SELECT sur `artist_profiles`, `media_items` et `subscription_plans` parmi les tables métier inspectées.
- `authenticated` ne possède pas INSERT/UPDATE/DELETE direct sur `payment_transactions`; seuls les SELECT prévus par la politique sont accordés. Cela explique pourquoi l'ancien `pagamento.html` ne doit pas faire d'INSERT direct.
- `user_roles` et `payment_provider_events` ont RLS activé sans politique directe. Leur accès doit rester réservé aux chemins privilégiés prévus.
- Aucun VIEW n'a été retourné dans les schémas public/private inspectés.

### 9.2 Fonctions de rôle

La fonction `private.has_role(text)` est `SECURITY DEFINER`, utilise un `search_path` vide, et vérifie le rôle de `auth.uid()`. Le rôle `authenticated` dispose de USAGE sur `private` et EXECUTE sur cette fonction, ce qui permet son emploi dans les politiques RLS.

L'ancienne fonction `public.has_role(text)` n'est plus exécutable par `anon` ni `authenticated` selon les privilèges actuellement observés. Ne pas la réactiver ; la fonction privée est l'helper utilisé par les politiques inspectées.

### 9.3 Storage

Le bucket `dsk-media` est privé, limité à 50 Mio et aux types MIME audio/images listés. Les politiques Storage séparent :
- lecture des médias approuvés d'artistes publiés ;
- lecture propriétaire et modération ;
- insertion sous dossier utilisateur avec tentative d'upload valide ;
- mise à jour/suppression bloquées pour les objets déjà référencés.

Aucun changement Storage n'est nécessaire sur la seule base de cette inspection.

### 9.4 Point restant à corriger : fail-open du trigger RLS

La fonction event trigger `public.rls_auto_enable()` active RLS sur les tables créées dans `public`, mais capture `WHEN OTHERS` et ne fait qu'écrire un message `RAISE LOG`. Si l'activation échoue, l'opération DDL peut continuer sans RLS : c'est un comportement fail-open.

L'état actuel des 12 tables est bon (RLS activé), mais le mécanisme de protection des futures tables n'est pas garanti. Il faut corriger ce comportement dans une migration contrôlée, en laissant remonter l'erreur afin de faire échouer la transaction de création de table. Ne pas corriger directement la base pendant cet audit.

### 9.5 Fonctions et paiements

- Les fonctions sensibles inspectées sont exécutables uniquement par les rôles prévus, sauf quelques fonctions trigger qui héritent de l'EXECUTE public mais ne peuvent pas être appelées comme fonctions ordinaires.
- `apply_payment_event` exige le rôle `service_role`, vérifie fournisseur, transaction, montant, devise, événement et empreinte de payload, et protège contre les doublons/régressions.
- Aucune Edge Function webhook n'est actuellement déployée pour appeler ce RPC après validation cryptographique d'une notification du prestataire. Le traitement automatique des paiements n'est donc pas prêt.
- `confirm_payment_manual` est limité aux rôles admin/finance et contrôle le montant/devise. Il s'agit d'un parcours manuel, pas d'une confirmation automatique.

## 10. Récupération des sept migrations : limite technique confirmée

La table `supabase_migrations.schema_migrations` expose uniquement les colonnes `version` et `name` pour les entrées interrogées. Elle conserve le registre des migrations appliquées, pas leur texte SQL source. Les sept noms/version sont récupérables, mais le contenu SQL original ne l'est pas depuis ce registre.

Il serait dangereux de fabriquer des fichiers SQL à partir du schéma final : cela ne reproduirait pas nécessairement l'ordre, les garde-fous, les triggers, les policies et les intentions de chaque migration.

Actions sûres :
1. Chercher les sept fichiers SQL originaux dans les historiques Git, branches, PR, exports ou sauvegardes de l'environnement ayant exécuté les migrations.
2. Vérifier le contenu retrouvé contre les objets distants et leur définition exacte.
3. Si les sources originales sont introuvables, créer une baseline/snapshot documentée du schéma actuel dans un environnement local contrôlé, sans la marquer comme migration à rejouer sur la base déjà migrée.
4. Ne jamais rejouer ces sept migrations sur le projet distant pour « resynchroniser » le dépôt.

Les sept identifiants distants sont consignés dans la section 8.1. Aucun SQL n'a été généré ou appliqué dans cette opération.

## 11. Tests possibles et limites

Les contrôles statiques confirment RLS activé, les privilèges de tables et les droits EXECUTE des fonctions inspectées. Les tests dynamiques d'isolation entre deux artistes ne peuvent pas être certifiés à partir de la base actuelle, car les tables métier consultées ne contiennent aucune ligne et aucun compte de test dédié n'a été fourni.

Avant production, il faudra créer deux comptes de test contrôlés et vérifier les refus/permissions pour anon, artiste A, artiste B, moderator, finance et admin, sans utiliser de comptes réels.


## 12. Contrôle final de la matrice de privilèges

Contrôles SQL complémentaires, toujours en lecture seule :

- `authenticated` possède USAGE sur le schéma `private` et EXECUTE sur `private.has_role(text)`.
- `anon` et `authenticated` ne peuvent pas exécuter l'ancienne fonction `public.has_role(text)`.
- Le bucket `dsk-media` est confirmé privé (`public=false`), 50 Mio.
- La table `subscription_plans` contient actuellement zéro plan.
- Les 12 tables publiques inventoriées ont RLS activé.
- Les fonctions métier de paiement `create_payment_request` et `confirm_payment_manual` sont exécutables par `authenticated`, mais pas par `anon`.
- `apply_payment_event`, `dsk_activate_subscription` et les fonctions de nettoyage privilégiées ne sont pas exécutables par `anon` ou `authenticated`.
- Aucun VIEW public ou privé n'a été détecté.

Le contrôle n'a pas exécuté d'écritures, n'a pas créé d'utilisateur de test et ne démontre pas encore l'isolation entre deux comptes réels. Les tests d'isolation multi-utilisateur restent un prérequis avant production.


## 13. Recherche des sources SQL dans GitHub

Recherche effectuée dans les branches visibles du dépôt (`main`, branche d'audit, conception tarifs, branche `arena`, branche tarifaire et branche paiement), dans les arbres de fichiers correspondants et dans les PR ouvertes/fermées retournées par l'API GitHub.

Résultat : seuls les deux fichiers SQL initiaux du 6 décembre sont présents dans les branches inspectées. Aucun des sept fichiers correspondant aux migrations distantes du 17 décembre n'a été retrouvé dans les branches ou PR retournées. La recherche des noms exacts dans les messages de commit n'a pas non plus retourné de commit correspondant.

Conclusion : les sources originales ne sont pas actuellement récupérables depuis l'historique GitHub visible de ce dépôt. Il faut les rechercher dans le workspace ou l'agent ayant exécuté les migrations, un export local, ou une sauvegarde externe. Ne pas fabriquer des sources et ne pas lancer de migration de resynchronisation sur la base distante.


## 14. Addendum de consolidation — 18 décembre 2026

Les constats des sections précédentes sont historiques et doivent être lus avec les mises à jour suivantes, vérifiées sur la branche `fix/phase1-payment-and-access` :

- Les sept migrations enregistrées dans l'historique Supabase du 17 décembre ont été restaurées comme fichiers SQL dans le dépôt. Leur contenu a été comparé aux statements distants disponibles : 7/7 correspondances exactes.
- La branche ajoute les migrations `20261217210000` (façade de rôles, trigger artiste et durcissement fail-closed), `20261217211000` (bootstrap idempotent des trois plans) et `20261217212000` (file de modération limitée). Le bootstrap prévoit START 250000, VIRAL 1500000 et LENDA 2500000 en unités mineures AOA.
- Le workflow GitHub Actions `50186974130`, commit `25617048214d08006a16410330c39a960738a76d`, est terminé avec succès : tests Node hors ligne, démarrage Supabase local jetable, application de toutes les migrations via `supabase db reset`, assertions SQL RLS/rôles/plans/index, contrôle Deno de l'Edge Function et arrêt de l'environnement local.
- Les PR #1 et #3 apportent les tarifs affichés et le flux sécurisé de paiement. Leur code utile est consolidé dans la branche #5, y compris l'affichage tarifaire de la page d'accueil et le traitement Edge.
- Les documents de conception des PR #2 et #4 sont rassemblés dans la branche #5. La conception dynamique des prix demeure une cible future ; elle n'est pas présentée comme livrée.
- Les comptes Auth de test n'ont pas été créés. Les tests d'isolation multi-utilisateur réels, les tests navigateur, les tests Storage en conditions réelles, les webhooks et le paiement réel restent à réaliser.

### État production non modifié

Aucune migration n'a été exécutée sur le projet Supabase distant, aucun plan n'y a été inséré, aucune Edge Function n'a été déployée et aucun compte Auth n'a été créé. L'historique distant ne contenait pas les migrations `202612060001` et `202612060002` au dernier contrôle ; leur réconciliation reste obligatoire avant toute commande de migration distante. La réussite du workflow local ne vaut pas autorisation ni preuve d'application en production.

### État du code après consolidation

La branche de consolidation reste la source de vérité jusqu'à sa fusion. Les fichiers et tests intégrés doivent être relus sur le dernier commit de cette branche et le workflow doit être relancé après les derniers changements de consolidation. Les sections antérieures qui disent que les sept sources SQL sont introuvables, que le paiement START est encore gratuit dans le code source, ou que le parcours navigateur insère directement dans `payment_transactions` décrivent l'état audité avant corrections et ne décrivent plus le contenu de la branche consolidée.
