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

### 7. Décisions encore requises avant implémentation

- Valider ou ajuster les limites provisoires de taille et de durée par type de média.
- Définir les quotas de stockage et de téléversement pour START, VIRAL et LENDA.
- Décider si le public peut télécharger des œuvres ou uniquement les écouter/visionner en streaming.
- Choisir les mécanismes de monétisation réellement prévus au lancement.
- Définir les règles de droits, de réclamation et de retrait, puis les faire relire juridiquement.

## Hors périmètre de cette conception

- Aucun changement réel de base Supabase ou d'Edge Function.
- Aucun déploiement.
- Aucune fusion de la PR #1.
- Aucune modification des tarifs au-delà des valeurs de référence documentées.
