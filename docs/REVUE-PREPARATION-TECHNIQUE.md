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
