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


## Conception fonctionnelle — Espace artiste, contenus et publication

### 1. Principe de responsabilité

DSK MUZIK PULSE fonctionne selon un circuit de soumission et de validation :

- **L'artiste est responsable de ses œuvres** : il fournit les fichiers, renseigne les métadonnées, confirme détenir les droits ou autorisations nécessaires et soumet chaque contenu.
- **L'administration est responsable de la modération** : elle examine les soumissions, demande des corrections, approuve ou refuse la publication et peut suspendre un contenu en cas de réclamation ou de problème.
- **La plateforme assure la publication technique** : après approbation administrative, le système publie le contenu et l'affiche dans les espaces publics appropriés.

L'artiste ne rend donc pas directement une œuvre visible au public sans contrôle préalable. L'administrateur n'a pas à téléverser manuellement chaque œuvre à la place de l'artiste.

### 2. Espace artiste — consultation et actions

L'espace artiste doit proposer au minimum les rubriques suivantes :

- **Tableau de bord** : état du compte, état du contrat, formule et échéance d'abonnement, notifications, état des œuvres et indicateurs disponibles.
- **Profil artiste** : nom de scène, biographie, photo, informations de contact et autres renseignements requis.
- **Mon contrat** : télécharger le contrat PDF, consulter les instructions, déposer le document rempli et signé à la main, suivre le contrôle administratif et télécharger la copie validée.
- **Mes œuvres / Dépôts** : créer un brouillon, importer un fichier, renseigner les métadonnées, enregistrer, soumettre, suivre le statut et répondre aux demandes de correction.
- **Mon catalogue** : consulter les œuvres approuvées et publiées, leurs liens publics et leurs informations ; demander une correction ou un retrait selon les règles de la plateforme.
- **Abonnement et paiements** : consulter les formules, le tarif applicable, l'historique des paiements et les échéances, ainsi que les notifications de changement de prix.
- **Revenus** : consulter les données de rémunération réellement disponibles et les paiements associés. Ne pas afficher de revenus estimés comme des sommes acquises.
- **Notifications et assistance** : recevoir les décisions de modération, alertes de contrat, informations de renouvellement et réponses de l'administration.

Tant que le contrat signé n'a pas été reçu et approuvé, l'artiste peut accéder aux fonctions nécessaires à son profil, à la consultation des règles et au suivi du contrat. En revanche, la soumission destinée à la publication publique et la monétisation restent verrouillées. Le déverrouillage intervient après validation administrative du contrat et satisfaction des autres conditions applicables au compte.

### 3. Types de contenus acceptés

Le catalogue doit prendre en charge les contenus multimédias, avec au minimum les familles suivantes :

**Audio**
- Singles, morceaux et titres musicaux ;
- albums et EP, avec regroupement de plusieurs pistes ;
- instrumentaux et compositions ;
- podcasts, épisodes et émissions audio ;
- autres contenus parlés ou sonores autorisés par les règles éditoriales.

**Vidéo**
- clips musicaux ;
- performances et concerts ;
- sessions live et captations ;
- interviews ;
- contenus promotionnels et autres vidéos autorisées.

**Autres contenus multimédias**
- catégories supplémentaires à définir au niveau du catalogue (par exemple visuels ou contenus promotionnels associés).
- Un visuel ou document complémentaire ne doit pas être confondu avec une œuvre audio/vidéo publiable et lisible comme telle.

La prise en charge d'un format dans l'interface ne signifie pas que tout fichier est automatiquement accepté : les formats, tailles maximales, durées, codecs, règles de qualité, quotas et limites par formule devront être spécifiés et testés avant développement.

### 4. Informations obligatoires lors d'un dépôt

Selon le type de contenu, le formulaire doit recueillir :

- titre et type/catégorie ;
- artiste principal et éventuels artistes collaborateurs ;
- description et langue ;
- pochette ou miniature ;
- fichier source audio ou vidéo ;
- date de publication souhaitée, si cette option est retenue ;
- crédits et ayants droit pertinents ;
- déclaration de l'artiste confirmant qu'il détient les droits ou autorisations nécessaires pour téléverser, héberger, diffuser et promouvoir le contenu ;
- informations complémentaires propres aux albums, épisodes ou séries.

Pour un album ou un EP, prévoir une entité de regroupement et une liste ordonnée de pistes, plutôt que de traiter chaque piste comme un album indépendant. Pour un podcast ou une émission, prévoir une série et ses épisodes lorsque nécessaire.

### 5. Circuit de modération et publication

Chaque dépôt suit un état explicite :

1. **Brouillon** : l'artiste prépare le contenu ; il n'est pas soumis.
2. **Soumis** : l'artiste a transmis le dépôt à l'administration.
3. **En vérification** : l'équipe examine les fichiers, les métadonnées et les déclarations de droits.
4. **À corriger** : l'administration précise les corrections nécessaires ; l'artiste peut modifier puis soumettre à nouveau.
5. **Approuvé** : l'administration autorise la publication.
6. **Publié** : le système rend le contenu visible dans le catalogue public.
7. **Refusé** : la publication n'est pas autorisée ; le motif est communiqué à l'artiste.
8. **Suspendu** : un contenu précédemment publié est temporairement masqué, notamment en cas de réclamation ou d'examen de droits.
9. **Retiré / archivé** : le contenu n'est plus distribué publiquement, avec conservation des traces nécessaires.

L'approbation est une décision de modération ; la publication est une opération technique distincte. Le système ne doit rendre le contenu public qu'après approbation, contrôles techniques réussis et vérification des conditions de compte. Toute action administrative doit être journalisée avec l'auteur, la date, le contenu concerné et, si applicable, le motif.

### 6. Espace administration — gestion des œuvres

Le tableau de bord administrateur doit fournir une file de modération avec :

- filtres par type (audio, vidéo, podcast, émission, autre), artiste, date et statut ;
- lecteur de prévisualisation sécurisé pour écouter ou visionner les fichiers soumis ;
- accès aux métadonnées et déclarations de droits ;
- actions approuver, demander une correction, refuser, suspendre ou rétablir ;
- champ de motif et commentaires destinés à l'artiste ;
- historique complet des décisions et versions du dépôt ;
- suivi des réclamations et demandes de retrait.

L'administration contrôle et autorise ; le système assure ensuite la publication. Les accès aux fichiers non publiés doivent rester privés et réservés aux personnes autorisées.

### 7. Contrat artiste — dépôt manuscrit et validation

Le parcours de contrat prévu est le suivant :

1. L'artiste télécharge le modèle PDF fourni par la plateforme.
2. Il complète les champs requis, imprime le document, le date et le signe à la main.
3. Il numérise ou photographie toutes les pages de manière lisible et les renvoie depuis son espace artiste.
4. L'administration vérifie la complétude, la lisibilité, l'identité et les signatures requises.
5. En cas de problème, le contrat est marqué « à corriger » et l'artiste reçoit le motif.
6. Après approbation, le contrat signé est conservé dans un stockage privé et son statut devient « validé ».

La plateforme conserve le fichier original du modèle, la version exacte du contrat, le document signé reçu, l'identifiant du compte artiste, les dates de dépôt et de validation, l'identité de l'administrateur validateur et l'historique des décisions. L'artiste peut consulter et télécharger sa copie validée. Un contrat validé ne doit pas être écrasé : toute modification contractuelle passe par une nouvelle version et un nouveau processus de signature.

Les contrats et pièces d'identité éventuelles sont des documents sensibles : accès privé, autorisations minimales, liens temporaires si nécessaire, journalisation des accès administratifs et politique de conservation/suppression à définir. Le modèle contractuel doit être validé par un juriste compétent au regard du droit applicable en Angola.

### 8. Expérience publique — découverte et lecture

Après publication, le public peut découvrir les œuvres dans des espaces adaptés :

- pages artiste et catalogue ;
- fiches de morceaux, albums, EP et playlists ;
- lecteur de streaming audio ;
- pages de podcasts, séries et épisodes ;
- lecteur vidéo pour clips, performances et autres vidéos approuvées ;
- recherche et filtres par artiste, type, genre ou catégorie, selon les métadonnées disponibles.

Les fichiers originaux ne doivent pas être exposés par des URL de stockage publiques permanentes si une distribution contrôlée est nécessaire. La conception technique devra séparer les fichiers privés en attente de modération des médias autorisés à la diffusion publique.

### 9. Règles de droits et de monétisation

Avant soumission, l'artiste doit déclarer disposer des droits ou autorisations nécessaires sur l'œuvre et ses éléments (musique, paroles, interprétation, image, vidéo, échantillons et contributions de tiers). Cette déclaration ne remplace pas les contrôles ni le traitement des réclamations.

L'approbation d'une œuvre ne signifie pas automatiquement qu'elle est monétisable. Les conditions de monétisation, les territoires, les licences, les règles de partage des revenus, les retraits et les contestations doivent être définis séparément dans le contrat et les règles de distribution. Ne pas promettre de rémunération ou de statistiques non prises en charge par le système.


## Spécifications techniques préliminaires des médias — propositions à valider

Cette section définit une base de travail pour l'implémentation. Les limites chiffrées ci-dessous sont des propositions initiales, pas des décisions commerciales définitives. Elles devront être confrontées au coût réel du stockage, du transcodage, de la bande passante et aux capacités des offres d'hébergement retenues.

### 1. Formats d'import proposés

| Type | Formats acceptés à l'import | Format de diffusion cible |
|---|---|---|
| Audio musical et podcast | MP3, WAV, FLAC, M4A/AAC | AAC ou MP3 adaptatif selon le lecteur |
| Vidéo | MP4 (H.264/AAC) en priorité ; MOV accepté si transcodable | HLS avec variantes de qualité |
| Images et pochettes | JPEG, PNG, WebP | WebP ou JPEG optimisé |
| Documents complémentaires | PDF | Téléchargement contrôlé, pas de lecteur média |

Les fichiers exécutables, archives non nécessaires et formats inconnus sont refusés. Le système vérifie le type réel du fichier, et pas seulement son extension. Les formats source non directement compatibles peuvent être acceptés uniquement si un transcodage fiable est disponible.

### 2. Limites d'import proposées pour le premier lancement

- Audio : maximum provisoire de 500 Mo par fichier et 3 heures par piste/épisode.
- Vidéo : maximum provisoire de 5 Go par fichier et 2 heures par vidéo.
- Images : maximum provisoire de 20 Mo par image.
- PDF de contrat : maximum provisoire de 20 Mo par document ; toutes les pages doivent être présentes et lisibles.

Ces plafonds sont des garde-fous de première version, à ajuster après tests réels sur mobile et mesure des coûts. L'interface doit afficher la limite avant le transfert, la progression, la possibilité de reprendre ou recommencer un transfert interrompu si le stockage le permet, et un message d'erreur exploitable.

### 3. Quotas par formule

Les quotas de stockage total, de nouveaux téléversements mensuels, du nombre d'œuvres et des durées de vidéo/audio ne sont pas encore fixés. Ils doivent être configurables par formule dans l'administration, et non codés en dur dans le client.

La conception doit distinguer :
- espace de stockage consommé par les fichiers originaux ;
- espace consommé par les versions transcodées et miniatures ;
- volume téléversé pendant une période de facturation ;
- nombre d'œuvres publiées ou en attente ;
- éventuelles limites de durée ou de taille par fichier.

Avant d'activer un quota, l'interface doit montrer à l'artiste sa consommation, sa limite, la taille estimée du nouveau dépôt et la conséquence d'un dépassement. Un dépassement doit bloquer proprement le nouveau dépôt ou proposer une formule supérieure, sans supprimer ni dépublier silencieusement les œuvres existantes.

Aucun chiffre de quota par START, VIRAL ou LENDA n'est réputé validé à ce stade.

### 4. Pipeline de traitement et sécurité des médias

1. Le fichier est reçu dans une zone de stockage privée de quarantaine.
2. Le serveur vérifie taille, type MIME réel, signature du fichier, intégrité et règles de sécurité.
3. Le serveur extrait les métadonnées techniques et génère une empreinte de fichier pour détecter les doublons éventuels.
4. Le média est transcodé vers un ou plusieurs formats de diffusion, si nécessaire.
5. L'administration prévisualise le média traité et les métadonnées.
6. Après approbation, le système déplace ou référence les versions autorisées dans l'espace de diffusion.
7. Les fichiers non approuvés restent privés ; les fichiers suspendus ou retirés cessent d'être servis au public.

Les opérations lourdes doivent être asynchrones avec états de traitement, tentatives contrôlées, journalisation et reprise après échec. Ne jamais faire confiance au navigateur pour déclarer un fichier sûr ou approuvé. Les accès aux originaux et contrats doivent être privés et contrôlés côté serveur.

### 5. Distribution et lecture

- Audio : lecture en streaming, avec prise en charge des métadonnées, pochettes, pistes d'album et épisodes de podcast.
- Vidéo : diffusion adaptative HLS recommandée pour les connexions mobiles variables ; générer plusieurs niveaux de qualité selon les capacités du service de transcodage.
- Les originaux ne sont pas téléchargeables publiquement par défaut.
- Les téléchargements hors ligne ou la mise à disposition des fichiers originaux nécessitent une décision produit, contractuelle et technique distincte.
- Prévoir une lecture mobile à faible débit, une reprise de lecture et des états d'erreur compréhensibles.
- Les contenus publiés doivent être servis depuis une infrastructure adaptée à la distribution de médias ; Supabase Storage ne doit pas être considéré automatiquement comme un CDN de streaming/transcodage.

### 6. Monétisation — séparation des mécanismes

La monétisation n'est pas encore définie. L'abonnement START/VIRAL/LENDA ne doit pas être confondu avec une rémunération de l'artiste pour les écoutes ou visionnages.

Avant développement, il faudra choisir explicitement si la plateforme prévoit :
- un abonnement donnant accès à des outils ou services de distribution ;
- des œuvres gratuites accessibles au public ;
- des œuvres payantes ou à accès réservé ;
- des revenus publicitaires ;
- une rémunération basée sur les écoutes/visionnages ;
- des ventes ou téléchargements payants.

Pour chaque mécanisme retenu, définir les territoires, la devise, la base de calcul, les frais et commissions, les seuils et calendriers de paiement, les justificatifs, les contestations, les remboursements et le traitement de la fraude. Aucun revenu artiste ne doit être calculé ou annoncé avant que la source de données et la règle de calcul soient vérifiables.

### 7. Décisions de conception retenues et points à valider avant implémentation

Les orientations produit suivantes sont retenues comme base de conception :

- Quotas administrables par formule, avec limites distinctes configurables pour START, VIRAL et LENDA. Aucun forfait illimité n'est présumé.
- Streaming public gratuit possible lorsque les droits et autorisations nécessaires sont vérifiés.
- Téléchargement commercial facultatif, activé œuvre par œuvre après autorisation explicite des titulaires de droits concernés et paiement confirmé lorsque l'œuvre est vendue.
- Architecture de monétisation multiple (ventes, publicité et rémunération liée aux écoutes/visionnages), avec activation progressive et sans promesse de rémunération avant validation des règles.
- Accès public mixte : œuvres gratuites et œuvres payantes, selon les autorisations, le contrat et la configuration de chaque œuvre.

Restent à définir avant implémentation : les valeurs chiffrées des quotas, les prix des œuvres, les commissions, les règles de partage entre ayants droit, les seuils et calendriers de paiement, les territoires, les taxes, les frais de paiement et les procédures de contestation. Ces paramètres ne doivent pas être inventés ni codés en dur.

## Hors périmètre de cette conception

- Aucun changement réel de base Supabase ou d'Edge Function.
- Aucun déploiement.
- Aucune fusion de la PR #1.
- Aucune modification des tarifs au-delà des valeurs de référence documentées.


## Politique de droits, d'accès public, de ventes et de rémunération — décision de conception

### 1. Principe directeur

DSK MUZIK PULSE agit comme une plateforme de distribution et de diffusion dans les limites des autorisations contractuelles obtenues. Le dépôt d'un fichier, la possession d'un compte artiste ou l'approbation éditoriale d'une œuvre ne confèrent pas à la plateforme, à l'artiste déposant ou au public des droits de propriété intellectuelle qui ne leur appartiennent pas.

L'artiste ou le déposant doit déclarer les droits qu'il détient et les autorisations qu'il a obtenues. Cette déclaration est nécessaire mais ne constitue pas, à elle seule, une preuve irréfutable de titularité. La plateforme doit prévoir une vérification proportionnée, un mécanisme de réclamation et une procédure de suspension/retrait.

La plateforme ne doit exploiter une œuvre que pour les usages, territoires, durées, supports et modes de monétisation explicitement couverts par les autorisations et contrats applicables.

### 2. Identifier les titulaires et les droits avant toute exploitation

Selon l'œuvre et l'enregistrement, les personnes ou entités concernées peuvent comprendre :

- auteur(s) des paroles ;
- compositeur(s) et arrangeur(s), selon les droits concernés ;
- artiste(s) interprète(s) et exécutant(s) ;
- producteur du phonogramme ou titulaire du master ;
- producteur audiovisuel, réalisateur ou autres titulaires de droits sur une vidéo ;
- éditeur, label, coproducteurs, représentants ou organismes de gestion collective, lorsque leurs droits ou mandats sont concernés ;
- titulaires de droits sur les samples, beats, instrumentaux, images, extraits, collaborations et autres éléments incorporés.

Un artiste peut cumuler plusieurs rôles, mais l'application ne doit jamais supposer qu'un chanteur possède automatiquement les droits sur la composition, le master, un beat acheté, un sample ou une vidéo.

Pour chaque œuvre, prévoir une fiche de droits avec, lorsque pertinent : titulaires, rôle, pourcentage ou quote-part documentée, preuve ou référence contractuelle, territoire, durée, usages autorisés, restrictions, statut de vérification et historique des modifications. Les parts déclarées par l'artiste ne deviennent pas des parts juridiquement validées sans les justificatifs et accords requis.

### 3. Séparer les usages : streaming, communication publique et téléchargement

Les autorisations doivent être distinctes au minimum pour :

- héberger et stocker le fichier source ;
- reproduire techniquement le fichier pour le traitement, la sauvegarde et le transcodage ;
- mettre l'œuvre à disposition et la diffuser en streaming audio ;
- diffuser ou mettre à disposition une vidéo ;
- utiliser des extraits, pochettes et visuels pour la promotion ;
- vendre une copie numérique ou accorder un téléchargement ;
- proposer un accès hors ligne ou une écoute réservée à un abonnement ;
- utiliser l'œuvre dans une publicité, une compilation ou une campagne promotionnelle.

Une autorisation de streaming ne vaut pas automatiquement autorisation de vente ou de téléchargement. Une autorisation de vente ne transfère pas au fan les droits d'auteur ou les droits sur le master.

### 4. Modèle d'accès public recommandé : gratuit et payant

Le catalogue utilise un modèle mixte, configuré œuvre par œuvre :

- **Gratuit en streaming** : le public peut écouter ou regarder sans payer lorsque cette exploitation est autorisée et que les licences nécessaires sont en place.
- **Payant à l'achat** : le fan paie pour obtenir l'accès défini à une copie numérique ou à un téléchargement lorsque la vente et la reproduction/distribution correspondantes sont autorisées.
- **Accès réservé** : une œuvre peut être réservée à une offre d'auditeur ou à une condition d'accès particulière uniquement si ce mécanisme est prévu au contrat et techniquement pris en charge.
- **Promotion ou extrait** : des extraits gratuits peuvent être proposés si leur durée, leur usage et leur diffusion sont autorisés.

Le statut gratuit ou payant doit être explicite et visible avant la lecture ou l'achat. Une œuvre ne doit jamais devenir payante ou téléchargeable à la suite d'un simple changement d'interface sans vérification des droits et information des personnes concernées.

Le fait qu'une écoute soit gratuite pour le fan ne signifie pas que la diffusion est libre de droits ou sans rémunération éventuelle des titulaires. Les obligations de licence et de rémunération applicables doivent être vérifiées avant le lancement.

### 5. Règles d'achat et de téléchargement pour le fan

Le téléchargement est désactivé par défaut et activé séparément pour chaque œuvre après vérification des autorisations.

Lorsqu'une œuvre est vendue :

- le prix, la devise, le format livré et les conditions d'utilisation sont affichés avant paiement ;
- la vente n'est considérée comme confirmée qu'après confirmation fiable du prestataire de paiement côté serveur ;
- un lien de téléchargement contrôlé ou un accès à la bibliothèque du fan est créé après confirmation ;
- le lien peut être temporaire et limité selon les règles de sécurité, sans empêcher l'accès légitime à un achat déjà effectué ;
- la plateforme conserve une preuve de transaction, la version des conditions acceptées et l'identifiant de l'œuvre/version vendue ;
- le fan obtient uniquement le droit d'usage personnel défini dans les conditions de vente, sous réserve du droit applicable ; il n'acquiert pas les droits d'auteur, le master ou le droit de redistribuer commercialement l'œuvre ;
- les règles de remboursement, d'annulation, de nouvelle récupération du fichier et de traitement des paiements échoués doivent être définies et affichées avant le lancement.

Ne pas promettre une protection absolue contre la copie : un fichier lisible peut être copié. La plateforme doit protéger les originaux, contrôler les accès et limiter les téléchargements non autorisés, sans prétendre rendre toute copie techniquement impossible.

Le téléchargement hors ligne dans une application, le téléchargement du fichier original haute qualité et la vente d'une copie MP3/WAV sont des produits distincts. Ils doivent avoir des autorisations, prix et conditions spécifiques.

### 6. Déclaration, vérification et gestion des réclamations

Avant soumission, l'artiste doit renseigner les ayants droit et confirmer les autorisations nécessaires pour chacun des usages demandés. Le formulaire doit demander, selon le cas :

- s'il est auteur, compositeur, interprète, producteur ou mandataire ;
- l'identité des collaborateurs et titulaires connus ;
- si le beat, l'instrumental, les samples et les images sont originaux, licenciés ou utilisés avec autorisation ;
- les éventuelles restrictions territoriales, temporelles ou commerciales ;
- les preuves de licence, cessions, mandats ou accords de collaboration disponibles.

Les statuts de droits doivent être distincts du statut de modération : « déclaré », « justificatifs demandés », « en vérification », « vérifié pour certains usages », « contesté », « suspendu ». L'approbation éditoriale ne doit pas effacer un statut de droits incomplet ou contesté.

Prévoir un canal de réclamation accessible aux titulaires de droits, un accusé de réception, la conservation des preuves, une évaluation par l'administration, une suspension proportionnée lorsque nécessaire, une demande de réponse à l'artiste et une décision motivée. Toute remise en ligne après contestation doit être tracée. Les obligations et délais exacts devront être définis par conseil juridique local.

### 7. Modèle de revenus : sources séparées et activation progressive

L'architecture financière doit distinguer les sources suivantes, sans les confondre avec les abonnements START, VIRAL et LENDA payés par les artistes :

**A. Ventes numériques**
- enregistrer le prix brut payé par le fan ;
- enregistrer séparément frais du prestataire de paiement, taxes, remboursements et autres retenues légitimes ;
- calculer le montant distribuable selon les contrats, les droits vérifiés et les règles légales applicables ;
- calculer la commission de DSK MUZIK PULSE selon le contrat de distribution ;
- produire un relevé détaillé par vente et par bénéficiaire.

**B. Écoutes et visionnages**
- collecter des événements de lecture fiables, dédupliqués et protégés contre la fraude ;
- distinguer lectures brutes, lectures admissibles et lectures invalidées ;
- ne pas attribuer une valeur monétaire fixe à une écoute avant d'avoir défini une source de revenus et une méthode de répartition vérifiables ;
- ne calculer une rémunération que sur les revenus réellement encaissés et selon les contrats/licences applicables.

**C. Publicité**
- enregistrer les revenus publicitaires réellement encaissés, les frais et les périodes ;
- définir les contenus et territoires éligibles ;
- établir une règle de partage contractuelle et vérifiable ;
- ne pas afficher de revenu publicitaire estimé comme un montant dû.

**D. Abonnements d'auditeurs ou accès réservés**
- traiter ces paiements séparément des abonnements des artistes ;
- définir les contenus inclus, les droits de diffusion et la méthode de répartition d'une éventuelle cagnotte ;
- ne pas supposer qu'un abonnement artiste donne droit à des revenus d'écoute.

La cible fonctionnelle est une architecture multi-sources (« multiple »). L'activation commerciale doit être progressive : les ventes, la publicité et les paiements basés sur les écoutes ne doivent être activés qu'après validation des contrats, du prestataire, de la comptabilité, des contrôles antifraude et des tests de versement. Au lancement, la plateforme peut publier des œuvres autorisées et mesurer les usages sans promettre de rémunération non encore opérationnelle.

### 8. Répartition financière : aucune commission arbitraire

Aucun pourcentage fixe entre artiste, ayants droit et plateforme n'est décidé dans ce document.

Pour chaque source de revenus, le contrat et le moteur de calcul devront préciser :

- la définition du revenu brut et du revenu net distribuable ;
- les frais de paiement et frais techniques déductibles, s'ils le sont contractuellement et légalement ;
- les taxes, retenues et remboursements ;
- la part de chaque ayant droit et la preuve qui justifie cette part ;
- la commission de la plateforme et les services couverts ;
- les seuils, devises, délais, moyens et justificatifs de paiement ;
- les traitements des litiges, soldes négatifs, remboursements et fraudes.

Ne pas recopier automatiquement les répartitions d'une autre plateforme, d'un organisme de gestion collective ou d'un distributeur. Les règles applicables en Angola, les mandats des organismes de gestion collective et les contrats des titulaires doivent être examinés par un juriste et un spécialiste comptable avant fixation des pourcentages.

### 9. Registre financier et espace artiste

Le système doit conserver des écritures traçables et non destructives pour chaque vente, revenu publicitaire, période de calcul, écoute admissible, retenue, remboursement et versement.

L'espace artiste doit distinguer clairement :
- revenus bruts ;
- frais et retenues ;
- montant net calculé ;
- montant en attente de validation ;
- montant disponible au paiement ;
- montant payé, date, référence et justificatif ;
- éventuel montant contesté ou bloqué.

Chaque ligne doit être rattachée à une source, une période, une œuvre, une transaction et une règle de répartition versionnée. Une modification de règle ne doit pas recalculer silencieusement les périodes déjà clôturées. Les corrections doivent produire des écritures d'ajustement auditables.

### 10. Conditions de mise en production

Avant d'activer une vente ou une rémunération, vérifier au minimum :

1. contrat de distribution et autorisations signés pour les usages concernés ;
2. identification et traitement des ayants droit et des éventuels mandats collectifs ;
3. validation juridique locale des contrats, des conditions de vente et des règles de retrait ;
4. prix, devise, taxes, frais et prestataire de paiement confirmés ;
5. calcul de répartition testé sur plusieurs titulaires et collaborations ;
6. rapprochement entre transactions encaissées, remboursements, soldes et versements ;
7. mécanismes antifraude pour écoutes, achats et comptes ;
8. relevés compréhensibles et piste d'audit disponible pour l'artiste et l'administration.

Tant que ces conditions ne sont pas satisfaites, les fonctionnalités financières concernées restent désactivées ou en mode test. Aucun revenu ne doit être annoncé comme acquis.

### 11. Quotas et administration — décision retenue

Les quotas seront administrables par formule, avec des limites START, VIRAL et LENDA configurables depuis l'administration. Le système doit suivre séparément les originaux, les versions transcodées, le volume de téléversement par période et le nombre d'œuvres. Aucun forfait illimité n'est prévu par défaut.

Les plafonds numériques et les éventuels coûts de dépassement restent à définir après mesure des coûts de stockage, de transcodage et de diffusion. Une modification de quota doit être historisée et ne doit pas supprimer ou dépublier automatiquement les contenus existants.

### 12. Résumé des orientations retenues

| Sujet | Orientation de conception |
|---|---|
| Quotas | Administrables par formule ; limites chiffrées à définir |
| Écoute / visionnage | Gratuit possible, si les droits et licences sont autorisés |
| Téléchargement | Désactivé par défaut ; vente/téléchargement autorisé œuvre par œuvre |
| Accès public | Mixte : gratuit, payant ou réservé selon les droits et le contrat |
| Revenus | Architecture multiple : ventes, publicité, écoutes/visionnages et accès réservés |
| Paiement artiste | Uniquement selon revenus encaissés, droits vérifiés et règles contractuelles |
| Commission plateforme | À négocier et valider ; aucun pourcentage arbitraire |
| Droit du fan | Accès ou licence d'usage définie ; aucun transfert de propriété intellectuelle |
| Contrôle des droits | Vérification, preuves, réclamations, suspension et historique |
| Validation juridique | Obligatoire avant activation commerciale en Angola |



## Diligence juridique en Angola — éléments à confirmer avant lancement

### État institutionnel à vérifier

Le PLANACULT annexé au Decreto Presidencial n.º 82/25, publié au Diário da República, I Série, n.º 68, du 14 avril 2025, indique dans son diagnostic du système national des droits d'auteur que les deux entités de gestion collective reconnues et en fonctionnement sont l'AUDAC et l'UNAC-SA, et que la reconnaissance de SADIA a été révoquée.

Cette mention officielle doit être prise en compte dans les vérifications institutionnelles. Une page du site de l'AUDAC consultée pendant la préparation du dossier mentionne encore SADIA parmi les associations liées à son réseau ; cette information en ligne paraît donc ne pas refléter entièrement l'état décrit dans le document officiel de 2025. Ne pas traiter cette page comme preuve du statut actuel de SADIA ou de son mandat.

Sources publiques à remettre au conseil juridique :
- Diário da República, Decreto Presidencial n.º 82/25, PLANACULT, I Série, n.º 68, 14 avril 2025, section 3.18 « Propriedade Intelectual », pages 12379–12380 : https://files.lex.ao/presidente-da-republica/2025/decreto-presidencial-n-o-82-25-de-14-de-abril/download/decreto-presidencial-n-o-82-25-de-14-de-abril_presidente-da-republica_lex-ao.pdf
- Portail AUDAC : https://www.audac.ao/
- Portail UNAC-SA : https://www.unacsa.ao/

### Questions à soumettre à l'avocat angolais

1. Confirmer le texte consolidé actuellement applicable à la Loi n.º 15/14 et ses règlements, ainsi que toute modification postérieure pertinente.
2. Confirmer le statut, les autorisations administratives, le répertoire, les mandats et le champ territorial de l'AUDAC et de l'UNAC-SA.
3. Déterminer, pour le streaming interactif à la demande, le téléchargement payant, la vente de fichiers numériques, la publicité, les abonnements d'auditeurs et la vidéo, quels droits doivent être obtenus directement auprès des titulaires et lesquels relèvent éventuellement d'une gestion collective.
4. Vérifier les règles de cumul, de non-cumul ou de répartition entre droits d'auteur, droits des artistes interprètes et droits des producteurs de phonogrammes.
5. Examiner les autorisations nécessaires pour les œuvres étrangères, les répertoires représentés par des sociétés étrangères et les territoires hors Angola.
6. Valider le contrat artiste–plateforme, la licence non exclusive de distribution, les garanties de titularité, les autorisations de collaborateurs, les samples, beats, clips et pochettes.
7. Valider les conditions de vente au fan, le droit d'usage du fichier téléchargé, les remboursements, les retraits et les litiges.
8. Déterminer les obligations de déclaration, de collecte, de reddition de comptes, de fiscalité et de paiement des ayants droit.
9. Examiner les règles de protection des données et les justificatifs à conserver dans les dossiers artistes et transactions.
10. Identifier les autorisations, déclarations ou contrats à obtenir avant le lancement commercial de DSK MUZIK PULSE.

### Questions à adresser séparément aux organismes de gestion collective

- Quels répertoires et catégories de titulaires représentez-vous actuellement ?
- Vos mandats couvrent-ils le streaming interactif et la mise à disposition à la demande sur une plateforme numérique ?
- Couvrez-vous les droits d'auteur, les droits des interprètes, les droits des producteurs de phonogrammes, ou seulement certaines catégories ?
- Quels usages nécessitent une licence auprès de votre organisme, et lesquels doivent être autorisés directement par les titulaires ?
- Comment sont traités les catalogues étrangers, les œuvres coécrites et les artistes déjà représentés par un autre organisme ?
- Quels tarifs, déclarations de répertoire, rapports d'utilisation et modalités de paiement s'appliquent à une plateforme comme DSK MUZIK PULSE ?
- Quelles données et quel format de reporting attendez-vous pour calculer et répartir les droits ?

Aucune réponse institutionnelle n'est présumée dans ce document. Les réponses doivent être obtenues par écrit et examinées par le conseil juridique avant toute mise en production.


## Mise à jour de consolidation — 18 décembre 2026

Ce document a été intégré à la branche de consolidation `fix/phase1-payment-and-access`. Les décisions métier restent la référence de conception. La PR #5 met désormais en œuvre le premier parcours sécurisé de demande de paiement, les rôles admin/moderator/finance, le dépôt média contrôlé et le provisionnement local des plans. La gestion dynamique et versionnée des prix, l'interface d'administration des tarifs, les notifications de renouvellement et les webhooks automatiques ne sont pas encore implémentés par cette phase. Les sections décrivant ces éléments restent des spécifications cibles, pas des fonctionnalités livrées. Aucun SQL n'a été appliqué à Supabase production et aucun plan n'y a été inséré.
