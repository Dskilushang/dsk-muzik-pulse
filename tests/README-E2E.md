# E2E — environnement isolé DSK MUZIK PULSE

## État

Cette infrastructure prépare six identités de test, mais ne crée aucun compte
automatiquement. Le seed doit être lancé séparément et uniquement après
autorisation explicite.

Le dépôt ne contient pas encore de configuration Playwright opérationnelle.
Les tests présents valident les garde-fous de cible et de seed ; ils ne constituent
pas encore des tests navigateur, RLS ou paiement de bout en bout.

## Cible locale recommandée

Démarrer une instance Supabase locale jetable avec la CLI, puis vérifier que
l'API locale répond sur `http://127.0.0.1:54321`.

Variables obligatoires :

- `E2E_TARGET_MODE=local`
- `E2E_PROJECT_REF=local`
- `E2E_API_URL=http://127.0.0.1:54321`
- `E2E_BROWSER_URL=http://127.0.0.1:54321`
- `E2E_RUN_ID=<identifiant-unique>`
- `E2E_REUSE_EXISTING=false`
- `E2E_PUBLISHABLE_KEY=<clé-publishable-locale>`
- `E2E_SERVICE_ROLE_KEY=<clé-service-locale>`

Renseigner aussi les douze variables des six identités :

- `E2E_ARTIST_A_EMAIL` / `E2E_ARTIST_A_PASSWORD`
- `E2E_ARTIST_B_EMAIL` / `E2E_ARTIST_B_PASSWORD`
- `E2E_ADMIN_EMAIL` / `E2E_ADMIN_PASSWORD`
- `E2E_MODERATOR_EMAIL` / `E2E_MODERATOR_PASSWORD`
- `E2E_FINANCE_EMAIL` / `E2E_FINANCE_PASSWORD`
- `E2E_ORDINARY_EMAIL` / `E2E_ORDINARY_PASSWORD`

Les six adresses doivent être uniques et utiliser le domaine réservé `.test`.
Les mots de passe doivent contenir au moins 12 caractères. Ne pas utiliser de
vraies adresses ni de vrais mots de passe.

## Tests et seed

Exécuter d'abord les tests sans réseau :

```bash
node --test tests/phase1-contracts.test.mjs tests/seed.test.mjs
```

Le seed n'est pas lancé par les tests. Après validation et autorisation :

```bash
node tests/seed.mjs
```

Le seed :
- refuse le projet de production avant la création du client Supabase ;
- refuse toute cible staging absente de `E2E_ALLOWED_STAGING_REFS` ;
- n'utilise aucun fallback vers `SUPABASE_URL` ou `SUPABASE_SERVICE_ROLE_KEY` ;
- crée deux profils artistes et trois rôles staff (`admin`, `moderator`, `finance`) ;
- laisse l'utilisateur ordinaire sans rôle et sans profil artiste ;
- refuse un compte existant par défaut ;
- en mode réutilisation, exige le marqueur exact du run et vérifie le mot de passe existant ;
- ne réinitialise jamais de mot de passe ;
- n'inscrit jamais la clé service dans la configuration navigateur ni dans le résultat.

## Cible staging

Le mode staging exige une référence explicite dans `E2E_ALLOWED_STAGING_REFS`,
une URL `https://<ref>.supabase.co` correspondante et le rejet permanent de
la référence de production. Ne pas utiliser staging tant qu'une procédure de
nettoyage ciblée et testée n'est pas disponible.

## Nettoyage et limites

Aucun nettoyage automatique n'est fourni. Ne pas exécuter le seed sur staging.
Pour les essais, préférer une base locale jetable qui peut être réinitialisée
localement. Ne jamais utiliser un nettoyage par adresse e-mail seule.

La clé `E2E_SERVICE_ROLE_KEY` est réservée au processus seed côté serveur.
Ne jamais la passer au navigateur, à Playwright, au frontend, à Git ou aux logs.
