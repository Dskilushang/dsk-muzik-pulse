# Conception — Gestion dynamique des tarifs DSK MUZIK PULSE

## Statut

Document de conception uniquement. Cette branche ne modifie ni `main`, ni Supabase, ni les Edge Functions déployées. La PR tarifaire #1 reste indépendante et non fusionnée.

## Objectif

Permettre à un administrateur autorisé de modifier les tarifs START, VIRAL et LENDA depuis le tableau de bord, sans modifier manuellement `index.html` ou `pagamento.html`, ni redéployer le site pour chaque changement de prix.

Tarifs de référence demandés actuellement :

| Formule | Prix mensuel |
|---|---:|
| START | 2 500 Kz |
| VIRAL | 15 000 Kz |
| LENDA | 25 000 Kz |

Ces montants sont des valeurs initiales, pas des tarifs permanents.

## Constat d'audit

### Dépôt GitHub sur `main`

- `index.html` contient les prix directement dans le HTML.
- `pagamento.html` contient un objet JavaScript `planos` avec les prix et montants codés en dur.
- `tableau-admin.html` gère actuellement les profils artistes et la modération des œuvres ; aucune interface de gestion des formules ou des tarifs n'y est présente.
- `espace-admin.html` authentifie l'administrateur via Supabase Auth puis contrôle le rôle `admin` avec RPC `has_role`.
- Les chemins des Edge Functions ne sont pas présents dans l'arbre du dépôt `main`, alors que deux fonctions sont déployées dans le projet Supabase.

### Base Supabase distante — lecture seule

- La table `public.subscription_plans` existe et contient déjà `code`, `name`, `price_minor`, `currency_code`, `billing_period`, `is_active` et `features`.
- RLS est activé. La politique actuelle autorise la lecture des formules actives au public et des formules aux administrateurs. Aucune politique client d'écriture n'a été trouvée sur cette table.
- La table `subscription_plans` ne contient actuellement aucune ligne. Les trois tarifs ne sont donc pas encore enregistrés dans cette source de données.
- `payment_transactions` conserve déjà le montant payé/demandé dans `amount_minor`, ainsi que le code de formule et l'identifiant de formule.
- `subscriptions` référence la formule par `plan_id`, mais ne conserve pas actuellement de version de tarif ou de montant payé propre à l'abonnement.
- La fonction SQL `create_payment_request` récupère le prix depuis `subscription_plans`, refuse les formules sans prix strictement positif et copie le prix dans `payment_transactions.amount_minor`.
- La fonction SQL `activate_free_plan` n'accepte actuellement que START lorsque son prix est égal à zéro.
- L'Edge Function déployée `create-payment-request` redirige actuellement le code START vers `activate_free_plan`, donc vers le parcours gratuit.
- Le `pagamento.html` présent sur `main` enregistre encore directement une transaction depuis le navigateur. Il ne passe pas par l'Edge Function déployée. Il masque aussi le paiement pour START.
- La PR #1 est ouverte en brouillon, non fusionnée, et ne modifie que `index.html` et `pagamento.html`. Son changement d'affichage START à 2 500 Kz ne rend pas le paiement START opérationnel.

## Architecture cible recommandée

### 1. Catalogue et versions de prix

Conserver `subscription_plans` comme catalogue stable des formules (code, nom, caractéristiques, activation), et introduire une table dédiée de versions tarifaires immuables, par exemple `subscription_plan_price_versions` :

- `id` UUID primaire ;
- `plan_id` référence vers `subscription_plans` ;
- `price_minor` montant en unité mineure ;
- `currency_code` (AOA) ;
- `billing_period` (monthly) ;
- `valid_from` et éventuellement `valid_until` ;
- `created_at`, `created_by`, et motif du changement ;
- contrainte garantissant une seule version courante par formule.

Les anciennes versions ne sont jamais écrasées ni supprimées lors d'une hausse ou d'une baisse de tarif. Une modification planifiée peut être préparée avec une date d'entrée en vigueur future.

### 2. Protection des abonnements existants et renouvellement

Ajouter à l'abonnement une référence à la version tarifaire acceptée (par exemple `price_version_id`). Lors de la création d'une demande de paiement, le serveur choisit la version en vigueur et enregistre le montant exact dans la transaction. Lors de la confirmation, l'abonnement conserve cette même version.

Un changement de tarif ne doit jamais recalculer rétroactivement le montant d'une transaction déjà créée ni modifier le prix de la période déjà payée.

**Politique de renouvellement validée :** le nouveau tarif s'applique au prochain renouvellement après notification préalable. La période déjà payée reste au tarif accepté au moment de son paiement. L'artiste peut résilier avant le renouvellement concerné et conserve l'accès jusqu'à la fin de la période payée.

**Préavis validé : 7 jours calendaires avant le renouvellement concerné.** Le délai doit être configurable par l'administration plutôt que figé dans le code. Le système doit enregistrer l'ancien tarif, le nouveau tarif, la date prévue d'effet, la date d'envoi et le canal de notification, ainsi que le résultat de l'envoi si disponible.

La notification doit indiquer clairement l'ancien et le nouveau prix, la date du prochain renouvellement au nouveau tarif et la manière de résilier avant ce renouvellement. Si la notification ne peut pas être envoyée ou si le préavis minimal n'est pas respecté, le système ne doit pas appliquer silencieusement le nouveau tarif à ce renouvellement : il doit conserver le tarif antérieur pour le renouvellement concerné ou reporter l'application, selon une règle à implémenter et tester explicitement.

### 3. Interface d'administration

Ajouter une section « Formules et tarifs » à `tableau-admin.html`, visible uniquement après validation serveur du rôle `admin` :

- afficher le prix courant, la devise, la périodicité et le statut de chaque formule ;
- modifier le prix avec validation (entier positif en unité mineure, affichage Kz) ;
- activer/désactiver une formule ;
- programmer une date d'effet ;
- configurer le préavis de notification (7 jours calendaires par défaut) ;
- afficher l'historique des versions, des notifications et l'auteur du changement ;
- demander une confirmation avant publication d'un nouveau tarif.

### 4. Protection serveur et notification

Ne pas autoriser le navigateur à modifier directement `subscription_plans` ou les versions tarifaires.

Créer une fonction RPC sécurisée ou une Edge Function d'administration qui :

- exige une session authentifiée ;
- vérifie le rôle via `private.has_role('admin')` côté serveur ;
- valide formule, montant, devise et date d'effet ;
- crée une nouvelle version sans altérer les précédentes ;
- planifie les notifications à envoyer au moins 7 jours calendaires avant le renouvellement concerné ;
- journalise chaque tentative et résultat d'envoi, avec le tarif annoncé, la date prévue d'effet et le canal ;
- écrit une entrée dans `admin_audit_logs` ;
- refuse les changements non autorisés.

Les politiques RLS restent restrictives. Aucun secret `service_role` ne doit être exposé dans le navigateur. Le mécanisme d'envoi (notification dans l'application, e-mail ou autre canal) reste à définir en fonction des coordonnées et moyens de contact réellement disponibles.

### 5. Parcours public et paiement

- `index.html` et `pagamento.html` lisent le catalogue et le tarif courant depuis Supabase, au lieu de contenir des prix codés en dur.
- Le navigateur ne décide jamais du montant à payer.
- `pagamento.html` appelle l'Edge Function `create-payment-request` avec le code de formule et le fournisseur ; le serveur lit la version tarifaire active et crée la transaction.
- **START est confirmé comme abonnement payant à 2 500 Kz/mois, sans période gratuite.** Le parcours START doit donc être converti explicitement en formule payante : retirer la branche gratuite de l'Edge Function et revoir `activate_free_plan` après analyse des dépendances. Ne pas simplement changer le texte affiché.
- Les moyens de paiement et la confirmation financière restent distincts : une demande créée est `pending`, et l'abonnement n'est activé qu'après vérification réelle du paiement.

## Séquence d'implémentation proposée

1. Valider la conception et les règles de renouvellement et de notification.
2. Créer une branche dédiée à l'implémentation, sans toucher à `main`.
3. Préparer une migration versionnée : table des versions tarifaires, clés étrangères, contraintes, index, RLS et fonctions serveur.
4. Insérer les trois tarifs initiaux dans une migration contrôlée : START 250000, VIRAL 1500000, LENDA 2500000 unités mineures (conversion ×100 à confirmer avec le fournisseur de paiement).
5. Adapter les RPC et l'Edge Function pour utiliser la version tarifaire en vigueur et stocker le prix accepté.
6. Ajouter le mécanisme de notification avec préavis configurable de 7 jours calendaires et journalisation des envois.
7. Ajouter l'interface d'administration et l'affichage public dynamique.
8. Tester les scénarios : lecture publique des tarifs actifs, refus des écritures directes, modification réservée à l'admin, planification future, notification dans les délais, échec d'envoi, historique immuable, création de paiement, prix stable d'une transaction existante, formule désactivée, résiliation avant renouvellement et START payant.
9. Faire relire les différences et les résultats de tests avant toute fusion ou application en production.

## Décisions métier validées

- **Renouvellement (option B) :** le nouveau tarif s'applique au prochain renouvellement après notification préalable. Le prix de la période déjà payée reste inchangé. L'artiste peut résilier avant le renouvellement et conserve l'accès jusqu'à la fin de la période payée.
- **Préavis :** 7 jours calendaires avant le renouvellement concerné. Le délai doit être configurable depuis l'administration.
- **START :** abonnement payant à 2 500 Kz/mois, sans période gratuite.

## Décisions complémentaires validées avant l'implémentation

- **Date d'effet — validée :** par défaut, un nouveau tarif s'applique immédiatement aux nouveaux abonnements dès sa publication. L'administrateur peut aussi programmer une date d'effet future. Pour les abonnés existants, le nouveau tarif s'applique uniquement au prochain renouvellement, après notification au moins 7 jours calendaires à l'avance.

## Hors périmètre de cette conception

- Aucun changement réel de base Supabase ou d'Edge Function.
- Aucun déploiement.
- Aucune fusion de la PR #1.
- Aucune modification des tarifs au-delà des valeurs de référence documentées.
