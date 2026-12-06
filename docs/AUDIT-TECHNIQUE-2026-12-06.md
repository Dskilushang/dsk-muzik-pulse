# Audit technique — DSK MUZIK PULSE
Date: 2026-12-06
Repository: Dskilushang/dsk-muzik-pulse
Branch audited: main
Scope: complete tracked file tree returned by GitHub (static HTML, README, .gitignore, assets). No live Firebase/Supabase console access and no browser/production test were performed.

## 1. Repository inventory
The main branch contains:
- index.html
- login.html
- minha-conta.html
- divulgação.html
- artistas.html
- pagamento.html
- espace-admin.html
- admin-login.html
- tableau-admin.html
- termos.html
- README.md
- .gitignore
- assets/images (favicon, application icon, header logo)

No package manifest, automated test suite, build pipeline, Supabase migrations, Firebase CLI configuration, Firestore rules file, or Storage rules file was found in the tracked tree.

## 2. Current backend
The application uses Firebase JS SDK 8.10.1:
- Firebase Authentication: login.html, minha-conta.html, espace-admin.html
- Cloud Firestore: index.html, login.html, minha-conta.html, pagamento.html, tableau-admin.html, artistas.html
- Firestore collections used: artistes and divulgacoes
- Storage SDK is not loaded and no upload implementation exists.
- Existing Firebase project configuration references project dsk-muzik-pulse.

## 3. Page-by-page findings
### index.html
- Public catalogue reads all approved documents from divulgacoes.
- Artist public profile lookup uses artist display name in the URL rather than a stable artist ID.
- Artist name, title, genre, cover URL and audio URL are interpolated into HTML strings; this creates DOM XSS/injection risk if database values are attacker-controlled.
- Tip modal only displays manual Unitel Money/Afrimoney/bank transfer instructions. No transaction is created or verified.
- Download link behavior depends on the remote media host and its CORS/content-disposition behavior.
- localStorage dsk_nome_artista is used as a UI hint, not a secure session.

### login.html
- Email/password Firebase Authentication is used.
- Sign-in writes/merges a profile into artistes/{uid}.
- Sign-up writes nome, email, plano, date and balance-like fields into the same document.
- No email verification or explicit profile/public-private separation is implemented in the inspected code.
- Client-side storage of artist name/email is not authorization.

### minha-conta.html
- Reads artist profile by auth UID and music submissions by uid.
- Music submission stores metadata and supplied audio/cover URLs in Firestore; no binary file upload.
- Profile update uses update(), which fails if the artist document is missing.
- Firestore values are interpolated into innerHTML.
- Wallet/statistics areas need verification; displayed financial values must not be treated as authoritative ledger balances.

### divulgação.html
- File input UI accepts MP3/WAV/M4A and displays a 50 MB message.
- Submit handler only displays a simulation alert and redirects. No Firebase Storage or other upload is performed.
- This form is currently disconnected from the real submission flow in minha-conta.html.

### artistas.html
- Loads the full artistes collection for a public profile lookup.
- The lookup can match an email substring as well as a display name, potentially exposing private account information and producing ambiguous matches.
- Music lookup uses artist display name rather than stable UID.
- Firestore content and URLs are inserted into HTML strings without safe DOM construction.

### pagamento.html
- Plans Start, Viral (25,000 Kz/month), and Lenda (40,000 Kz/month) are presented.
- Clicking confirmation writes a plan and statusPagamento: En attente de validation into the artist profile.
- It does not verify receipt, create a payment transaction, renew a subscription, or integrate a payment provider.
- Financial state should be moved to protected subscription/payment tables, not trusted to client profile writes.

### espace-admin.html
- Firebase Auth checks the supplied email in client code and signs in with Firebase.
- On success it writes a browser sessionStorage flag. This flag is not an authorization boundary.

### admin-login.html
- Uses a separate localStorage flag, while the other admin pages use sessionStorage.
- The inspected guard redirects to the same login page when the flag is absent; the page is internally inconsistent and should not be used as the admin security mechanism.

### tableau-admin.html
- Uses only the modifiable sessionStorage flag to guard the page.
- Loads all artist profiles and submissions from Firestore.
- Builds HTML using Firestore values and inline event handlers.
- Admin actions update payment and submission status from the browser. Authorization must be enforced server-side/database-side through Supabase RLS and trusted admin roles.

### termos.html
- Privacy/terms text still claims Firebase and Cloudinary usage; Cloudinary is not present in the inspected implementation.
- Policy must be rewritten to describe actual data flows, storage provider, retention, user rights and payment handling after migration.

## 4. Security and data-integrity risks
1. Public/private artist data is mixed in artistes. Public pages query the full collection.
2. Client-side admin flags do not provide authorization.
3. HTML interpolation of untrusted database fields creates XSS risk.
4. Payments, subscriptions, wallet balances and commissions are not backed by an authoritative transaction ledger.
5. Music uploads are not implemented; URLs can point to arbitrary external resources.
6. Artist relationships use display names in public lookups rather than immutable IDs.
7. No Firestore/Storage rules files or deployment configuration are tracked in this repository. Actual deployed rules remain unverified.
8. No automated tests or documented deployment/build instructions are present.

## 5. Migration requirements
Before switching production:
- Export and verify Firestore documents from both collections.
- Inventory Firebase Auth users and determine a safe identity/password migration method. Never export plaintext passwords.
- Back up all existing records and preserve Firebase UID mapping.
- Create Supabase Auth users and relational tables with foreign keys.
- Separate private account data from public artist profiles.
- Enforce Row Level Security on every exposed table; keep service-role credentials server-side only.
- Use a private payment/transaction ledger and audited admin actions.
- Decide and test a media storage strategy against the Free plan's 1 GB file-storage limit; do not promise unlimited free audio hosting.
- Run a parallel validation period before switching production traffic.
- Keep Firebase intact until user accounts, metadata, media and permissions have been reconciled and tested.

## 6. Migration status
NOT MIGRATED. No Supabase project was modified. No Firebase data was modified. No browser or production test was performed.
A Supabase project target is still required: the user's Supabase organization already showed two active projects on the Free plan, and dskilushang-hub-central has not been identified. Do not pause, delete, overwrite, or repurpose any existing project without an explicit, informed decision.


## 7. Suivi de migration Supabase — 6 décembre 2026

Travaux versionnés ensuite sur `main` :

- Configuration du projet Supabase `kzjaonblcijfynimauti` et client navigateur partagé.
- Migration des pages d'inscription/connexion vers Supabase Auth.
- Migration du compte artiste, du catalogue public et des profils artistes vers PostgreSQL/Supabase.
- Migration de la connexion administrateur et de la modération vers les rôles Supabase/RLS.
- Enregistrement des demandes de paiement en statut `pending`, sans activation automatique d'abonnement.
- Téléversement des fichiers audio/couvertures préparé via le bucket privé `dsk-media` et URL signées.
- Retrait des SDK et appels Firebase/Firestore des pages applicatives vérifiées.
- Ajout des migrations SQL `202612060001_initial_schema.sql` et `202612060002_storage_bucket.sql`.

### État non certifié

- Les migrations SQL ne sont pas encore confirmées comme appliquées au projet Supabase distant.
- Aucune migration des anciens comptes Firebase Auth ni des documents Firestore n'a été exécutée.
- Aucun test navigateur de bout en bout, test réel d'upload, test RLS distant ou test de paiement n'a été effectué.
- La validation sécurisée des paiements, l'activation d'abonnements, les pourboires et les commissions restent à implémenter.
- Les anciens comptes/données doivent être sauvegardés avant toute suppression de l'ancien projet Firebase.

Les modifications du dépôt ne doivent pas être confondues avec un déploiement ou une migration de données déjà exécutés.
