# SquadGrid

Site pour créer des bingos de défis entre amis : grille commune (3×3 à 6×6), points par case,
bonus de lignes et de grille complète, dates de début et de fin, gagnants et perdants avec
récompense ou gage, classement en direct. Compte Google facultatif : un pseudo et un lien suffisent pour jouer.

## Fonctionnement

- Tout le site tient dans `index.html` (HTML, CSS et JavaScript, sans étape de build).
- Les données sont dans Supabase (offre gratuite). Sans configuration, le site tourne en
  **mode démo** : les données restent dans le navigateur.
- Le créateur reçoit un **lien organisateur** (modifier, supprimer, retirer un joueur).
  Chaque joueur a un **lien perso** pour retrouver sa grille sur un autre appareil.
- Avec un **compte** (connexion Google via Supabase Auth), ses bingos (hôte et joueur) suivent
  sur tous ses appareils, sans liens secrets. À la première connexion, les bingos déjà présents
  sur l'appareil sont rattachés au compte.

## Mise en route

1. Créer un projet sur [supabase.com](https://supabase.com), ou réutiliser un projet existant : tout est préfixé `bingo_`.
2. SQL Editor : coller `supabase/setup.sql` et l'exécuter.
3. Project Settings > API : copier la Project URL et la clé `anon` / publishable dans
   `SUPABASE_URL` et `SUPABASE_KEY` en haut du script de `index.html`.
4. Connexion Google (facultatif) :
   - [Google Cloud Console](https://console.cloud.google.com/apis/credentials) > Créer des identifiants >
     ID client OAuth > Application Web. URI de redirection autorisé :
     `https://<ref>.supabase.co/auth/v1/callback`.
   - Supabase > Authentication > Sign In / Providers > Google : activer, coller l'ID client et le secret.
   - Supabase > Authentication > URL Configuration : Site URL = adresse du site (GitHub Pages).
5. GitHub : Settings > Pages > Deploy from a branch > `main` / root.

La clé `anon` est publique par nature : la sécurité repose sur les règles RLS et les fonctions
de `setup.sql` (aucune écriture directe dans les tables).
