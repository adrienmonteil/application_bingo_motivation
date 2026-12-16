# Squadingo

Site pour créer des bingos de défis entre amis : grille commune (3×3 à 6×6), points par case,
bonus de lignes et de grille complète, dates de début et de fin, gagnants et perdants avec
récompense ou gage, classement en direct. Connexion obligatoire avec un compte Google.

## Fonctionnement

- Tout le site tient dans `index.html` (HTML, CSS et JavaScript, sans étape de build).
  Polices (`fonts/`) et librairie Supabase (`vendor/`) sont servies par le site lui-même :
  aucun appel à Google Fonts ni à un CDN.
- Les données sont dans Supabase (offre gratuite). Sans configuration, le site tourne en
  **mode démo** : les données restent dans le navigateur.
- Connexion avec Google (Supabase Auth) : les bingos (hôte et joueur) suivent sur tous les appareils.
- Mon compte : pseudo, thème (auto, clair, sombre), couleur de l'interface, export des données (JSON),
  suppression du compte. Page « Mentions légales et confidentialité » : `#infos`
  (contact modifiable via `CONTACT` en haut du script).

## Mise en route

1. Créer un projet sur [supabase.com](https://supabase.com), ou réutiliser un projet existant : tout est préfixé `bingo_`.
2. SQL Editor : coller `supabase/setup.sql` et l'exécuter (à relancer après chaque mise à jour du fichier).
3. Project Settings > API : copier la Project URL et la clé `anon` / publishable dans
   `SUPABASE_URL` et `SUPABASE_KEY` en haut du script de `index.html`.
4. Connexion Google :
   - [Google Cloud Console](https://console.cloud.google.com/apis/credentials) > Créer des identifiants >
     ID client OAuth > Application Web. URI de redirection autorisé :
     `https://<ref>.supabase.co/auth/v1/callback`.
   - Supabase > Authentication > Sign In / Providers > Google : activer, coller l'ID client et le secret.
   - Supabase > Authentication > URL Configuration : Site URL = adresse du site (GitHub Pages).
5. Notifications (facultatif, gratuit) :
   - SQL Editor : relancer `supabase/setup.sql` (tables `bingo_push_*`, déclencheur sur les cases validées, extension `pg_net`).
   - Edge Functions > Deploy a new function > Via Editor : nom `bingo-push`, coller
     `supabase/functions/bingo-push/index.ts`, puis dans ses Details décocher « Verify JWT with legacy secret » (ou « Enforce JWT verification »).
   - Edge Functions > Secrets : `VAPID_KEYS` = paire de clés VAPID en JSON (`{"publicKey":{…},"privateKey":{…}}`, format JWK).
     La clé publique correspondante va dans `VAPID_PUBLIC` en haut du script de `index.html`.
   - Chacun active ensuite les notifications dans Mon compte. Sur iPhone : site ajouté à l'écran d'accueil (iOS 16.4+).
6. GitHub : Settings > Pages > Deploy from a branch > `main` / root.

La clé `anon` est publique par nature : la sécurité repose sur les règles RLS et les fonctions
de `setup.sql` (aucune écriture directe dans les tables).
