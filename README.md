# Bingo entre amis

Site pour créer des bingos de défis entre amis : grille commune (3×3 à 6×6), points par case,
bonus de lignes et de grille complète, dates de début et de fin, gagnants et perdants avec
récompense ou gage, classement en direct. Pas de compte : un pseudo et un lien suffisent.

## Fonctionnement

- Tout le site tient dans `index.html` (HTML, CSS et JavaScript, sans étape de build).
- Les données sont dans Supabase (offre gratuite). Sans configuration, le site tourne en
  **mode démo** : les données restent dans le navigateur.
- Le créateur reçoit un **lien organisateur** (modifier, supprimer, retirer un joueur).
  Chaque joueur a un **lien perso** pour retrouver sa grille sur un autre appareil.

## Mise en route

1. Créer un projet sur [supabase.com](https://supabase.com), ou réutiliser un projet existant : tout est préfixé `bingo_`.
2. SQL Editor : coller `supabase/setup.sql` et l'exécuter.
3. Project Settings > API : copier la Project URL et la clé `anon` / publishable dans
   `SUPABASE_URL` et `SUPABASE_KEY` en haut du script de `index.html`.
4. GitHub : Settings > Pages > Deploy from a branch > `main` / root.

La clé `anon` est publique par nature : la sécurité repose sur les règles RLS et les fonctions
de `setup.sql` (aucune écriture directe dans les tables).
