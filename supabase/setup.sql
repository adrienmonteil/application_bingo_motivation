-- Squadingo : base de données Supabase
-- Tout est préfixé « bingo_ » : peut s'installer dans un projet Supabase existant sans toucher au reste.
-- À coller dans Supabase > SQL Editor > New query, puis « Run ». Peut être relancé sans risque (mise à jour).

create table if not exists public.bingo_games (
  id text primary key,
  config jsonb not null,
  created_at timestamptz not null default now()
);

create table if not exists public.bingo_admin_keys (
  bingo_id text primary key references public.bingo_games(id) on delete cascade,
  key text not null
);

create table if not exists public.bingo_players (
  id uuid primary key default gen_random_uuid(),
  bingo_id text not null references public.bingo_games(id) on delete cascade,
  name text not null check (char_length(name) between 1 and 30),
  ticks jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists bingo_players_bingo_idx on public.bingo_players(bingo_id);

create table if not exists public.bingo_player_keys (
  player_id uuid primary key references public.bingo_players(id) on delete cascade,
  secret text not null
);

-- Comptes (Supabase Auth) : un bingo hôte ou un joueur peut être rattaché à un compte.
alter table public.bingo_admin_keys add column if not exists user_id uuid references auth.users(id) on delete set null;
alter table public.bingo_player_keys add column if not exists user_id uuid references auth.users(id) on delete set null;
create index if not exists bingo_admin_keys_user_idx on public.bingo_admin_keys(user_id);
create index if not exists bingo_player_keys_user_idx on public.bingo_player_keys(user_id);

-- Lecture publique des bingos et joueurs (il faut connaître l'identifiant du bingo).
-- Aucune écriture directe : tout passe par les fonctions ci-dessous.
alter table public.bingo_games enable row level security;
alter table public.bingo_players enable row level security;
alter table public.bingo_admin_keys enable row level security;
alter table public.bingo_player_keys enable row level security;

grant select on public.bingo_games, public.bingo_players to anon, authenticated;
revoke all on public.bingo_admin_keys, public.bingo_player_keys from anon, authenticated;

drop policy if exists "lecture" on public.bingo_games;
create policy "lecture" on public.bingo_games for select using (true);
drop policy if exists "lecture" on public.bingo_players;
create policy "lecture" on public.bingo_players for select using (true);

create or replace function public.bingo__token() returns text language sql volatile as $$
  select replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '')
$$;

create or replace function public.bingo__check_config(p jsonb) returns void language plpgsql as $$
declare n int;
begin
  if octet_length(p::text) > 100000 then raise exception 'config trop grande'; end if;
  n := (p->>'size')::int;
  if n is null or n < 3 or n > 6 then raise exception 'taille invalide'; end if;
  if jsonb_array_length(p->'cells') <> n * n then raise exception 'nombre de cases invalide'; end if;
  if exists (select 1 from jsonb_array_elements(p->'cells') c
             where coalesce(btrim(c->>'name'), '') = '') then
    raise exception 'case vide';
  end if;
end $$;

create or replace function public.bingo_create(p_config jsonb)
returns json language plpgsql security definer set search_path = public as $$
declare v_id text := substr(public.bingo__token(), 1, 12); v_key text := public.bingo__token();
begin
  perform public.bingo__check_config(p_config);
  insert into bingo_games(id, config) values (v_id, p_config);
  insert into bingo_admin_keys(bingo_id, key, user_id) values (v_id, v_key, auth.uid());
  return json_build_object('id', v_id, 'key', v_key);
end $$;

create or replace function public.bingo_update(p_id text, p_key text, p_config jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from bingo_admin_keys where bingo_id = p_id and key = p_key) then
    raise exception 'clé invalide';
  end if;
  perform public.bingo__check_config(p_config);
  if (select (config->>'size')::int from bingo_games where id = p_id) <> (p_config->>'size')::int then
    raise exception 'la taille ne peut pas changer';
  end if;
  update bingo_games set config = p_config where id = p_id;
end $$;

create or replace function public.bingo_delete(p_id text, p_key text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from bingo_admin_keys where bingo_id = p_id and key = p_key) then
    raise exception 'clé invalide';
  end if;
  delete from bingo_games where id = p_id;
end $$;

create or replace function public.bingo_join(p_bingo text, p_name text)
returns json language plpgsql security definer set search_path = public as $$
declare v_pid uuid; v_secret text := public.bingo__token();
begin
  if not exists (select 1 from bingo_games where id = p_bingo) then raise exception 'bingo introuvable'; end if;
  -- un compte = un seul joueur par bingo
  if auth.uid() is not null then
    select p.id, k.secret into v_pid, v_secret from bingo_players p join bingo_player_keys k on k.player_id = p.id
      where p.bingo_id = p_bingo and k.user_id = auth.uid() limit 1;
    if v_pid is not null then return json_build_object('player_id', v_pid, 'secret', v_secret); end if;
    v_secret := public.bingo__token();
  end if;
  if (select count(*) from bingo_players where bingo_id = p_bingo) >= 50 then raise exception 'bingo complet'; end if;
  insert into bingo_players(bingo_id, name) values (p_bingo, btrim(p_name)) returning id into v_pid;
  insert into bingo_player_keys(player_id, secret, user_id) values (v_pid, v_secret, auth.uid());
  return json_build_object('player_id', v_pid, 'secret', v_secret);
end $$;

create or replace function public.bingo_set_ticks(p_player uuid, p_secret text, p_ticks jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare c jsonb;
begin
  if not exists (select 1 from bingo_player_keys where player_id = p_player and secret = p_secret) then
    raise exception 'clé invalide';
  end if;
  if octet_length(p_ticks::text) > 50000 then raise exception 'trop de données'; end if;
  select b.config into c from bingo_games b join bingo_players p on p.bingo_id = b.id where p.id = p_player;
  -- marge pour les fuseaux horaires : refus seulement s'il n'est le jour du début nulle part sur Terre (UTC+14 → UTC-12)
  if (now() at time zone 'UTC' + interval '14 hours')::date < (c->>'start')::date then
    raise exception 'le bingo n''a pas encore commencé';
  end if;
  if (now() at time zone 'UTC' - interval '12 hours')::date > (c->>'end')::date then
    raise exception 'le bingo est terminé';
  end if;
  update bingo_players set ticks = p_ticks where id = p_player;
end $$;

create or replace function public.bingo_remove_player(p_bingo text, p_key text, p_player uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from bingo_admin_keys where bingo_id = p_bingo and key = p_key) then
    raise exception 'clé invalide';
  end if;
  delete from bingo_players where id = p_player and bingo_id = p_bingo;
end $$;

-- Rattache au compte connecté les bingos créés ou rejoints sans compte (clés gardées sur l'appareil).
create or replace function public.bingo_claim(p_admins jsonb, p_players jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare x jsonb;
begin
  if auth.uid() is null then raise exception 'non connecté'; end if;
  if jsonb_array_length(coalesce(p_admins, '[]')) > 500 or jsonb_array_length(coalesce(p_players, '[]')) > 500 then
    raise exception 'trop de données';
  end if;
  for x in select * from jsonb_array_elements(coalesce(p_admins, '[]')) loop
    update bingo_admin_keys set user_id = auth.uid()
      where bingo_id = x->>'id' and key = x->>'key' and user_id is null;
  end loop;
  for x in select * from jsonb_array_elements(coalesce(p_players, '[]')) loop
    update bingo_player_keys k set user_id = auth.uid()
      where k.player_id::text = x->>'pid' and k.secret = x->>'secret' and k.user_id is null
        and not exists (select 1 from bingo_player_keys k2 join bingo_players p2 on p2.id = k2.player_id
                        join bingo_players p on p.id = k.player_id
                        where k2.user_id = auth.uid() and p2.bingo_id = p.bingo_id);
  end loop;
end $$;

-- Les bingos du compte connecté, avec ses clés (hôte et joueur).
create or replace function public.bingo_mine()
returns table(id text, config jsonb, key text, player_id uuid, secret text)
language sql stable security definer set search_path = public as $$
  select g.id, g.config, a.key, pl.id, pl.secret
  from bingo_games g
  left join bingo_admin_keys a on a.bingo_id = g.id and a.user_id = auth.uid()
  left join lateral (select p.id, k.secret from bingo_players p join bingo_player_keys k on k.player_id = p.id
                     where p.bingo_id = g.id and k.user_id = auth.uid() limit 1) pl on true
  where auth.uid() is not null and (a.bingo_id is not null or pl.id is not null)
  order by g.created_at desc
$$;

-- Un joueur quitte un bingo (ses cases sont effacées).
create or replace function public.bingo_leave(p_player uuid, p_secret text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from bingo_player_keys where player_id = p_player and secret = p_secret) then
    raise exception 'clé invalide';
  end if;
  delete from bingo_players where id = p_player;
end $$;

-- Profil (pseudo, thème, couleur) : chacun ne voit et ne modifie que le sien.
create table if not exists public.bingo_profiles (
  user_id uuid primary key default auth.uid() references auth.users(id) on delete cascade,
  pseudo text check (char_length(pseudo) <= 30),
  theme text check (theme in ('auto', 'light', 'dark')),
  color text check (color in ('vert', 'bleu', 'rouge', 'violet', 'dore')),
  updated_at timestamptz not null default now()
);
alter table public.bingo_profiles enable row level security;
revoke all on public.bingo_profiles from anon;
grant select, insert, update on public.bingo_profiles to authenticated;
drop policy if exists "soi" on public.bingo_profiles;
create policy "soi" on public.bingo_profiles for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- Suppression du compte : bingos créés (pour tous), participations, profil, puis le compte lui-même.
create or replace function public.bingo_delete_account()
returns void language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid();
begin
  if v_uid is null then raise exception 'non connecté'; end if;
  delete from bingo_games g using bingo_admin_keys a where a.bingo_id = g.id and a.user_id = v_uid;
  delete from bingo_players p using bingo_player_keys k where k.player_id = p.id and k.user_id = v_uid;
  delete from bingo_profiles where user_id = v_uid;
  delete from auth.users where id = v_uid;
end $$;

revoke all on function public.bingo__token() from public, anon, authenticated;
revoke all on function public.bingo__check_config(jsonb) from public, anon, authenticated;
grant execute on function public.bingo_create(jsonb) to anon, authenticated;
grant execute on function public.bingo_update(text, text, jsonb) to anon, authenticated;
grant execute on function public.bingo_delete(text, text) to anon, authenticated;
grant execute on function public.bingo_join(text, text) to anon, authenticated;
grant execute on function public.bingo_set_ticks(uuid, text, jsonb) to anon, authenticated;
grant execute on function public.bingo_remove_player(text, text, uuid) to anon, authenticated;
revoke all on function public.bingo_claim(jsonb, jsonb) from public, anon;
revoke all on function public.bingo_mine() from public, anon;
grant execute on function public.bingo_claim(jsonb, jsonb) to authenticated;
grant execute on function public.bingo_mine() to authenticated;
grant execute on function public.bingo_leave(uuid, text) to anon, authenticated;
revoke all on function public.bingo_delete_account() from public, anon;
grant execute on function public.bingo_delete_account() to authenticated;

-- Classement en direct
do $$ begin
  alter publication supabase_realtime add table public.bingo_players;
exception when duplicate_object then null; end $$;
do $$ begin
  alter publication supabase_realtime add table public.bingo_games;
exception when duplicate_object then null; end $$;

-- ---------- Notifications (Web Push) ----------
-- Abonnements des appareils : un par navigateur, rattaché au compte. Lus seulement par la fonction Edge « bingo-push ».
create table if not exists public.bingo_push_subs (
  endpoint text primary key check (char_length(endpoint) <= 1000),
  user_id uuid not null references auth.users(id) on delete cascade,
  p256dh text not null check (char_length(p256dh) <= 200),
  auth text not null check (char_length(auth) <= 100),
  created_at timestamptz not null default now()
);
create index if not exists bingo_push_subs_user_idx on public.bingo_push_subs(user_id);
alter table public.bingo_push_subs enable row level security;
revoke all on public.bingo_push_subs from anon, authenticated;

-- Cases déjà notifiées (une case validée = une seule notification, même si la fonction est rappelée).
create table if not exists public.bingo_push_log (
  player_id uuid not null references public.bingo_players(id) on delete cascade,
  cell int not null,
  tick_at bigint not null,
  primary key (player_id, cell, tick_at)
);
alter table public.bingo_push_log enable row level security;
revoke all on public.bingo_push_log from anon, authenticated;

create or replace function public.bingo_push_save(p_endpoint text, p_p256dh text, p_auth text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'non connecté'; end if;
  if p_endpoint !~ '^https://' then raise exception 'adresse invalide'; end if;
  insert into bingo_push_subs(endpoint, user_id, p256dh, auth) values (p_endpoint, auth.uid(), p_p256dh, p_auth)
    on conflict (endpoint) do update set user_id = excluded.user_id, p256dh = excluded.p256dh, auth = excluded.auth;
  -- 10 appareils au plus par compte : on garde les plus récents
  delete from bingo_push_subs where user_id = auth.uid() and endpoint not in
    (select endpoint from bingo_push_subs where user_id = auth.uid() order by created_at desc limit 10);
end $$;

create or replace function public.bingo_push_remove(p_endpoint text)
returns void language sql security definer set search_path = public as $$
  delete from bingo_push_subs where endpoint = p_endpoint and user_id = auth.uid()
$$;

-- Notifications coupées pour un bingo donné (par défaut, tous les bingos du compte notifient).
create table if not exists public.bingo_push_mutes (
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  bingo_id text not null references public.bingo_games(id) on delete cascade,
  primary key (user_id, bingo_id)
);
alter table public.bingo_push_mutes enable row level security;
revoke all on public.bingo_push_mutes from anon;
grant select, insert, delete on public.bingo_push_mutes to authenticated;
drop policy if exists "soi" on public.bingo_push_mutes;
create policy "soi" on public.bingo_push_mutes for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

revoke all on function public.bingo_push_save(text, text, text) from public, anon;
revoke all on function public.bingo_push_remove(text) from public, anon;
grant execute on function public.bingo_push_save(text, text, text) to authenticated;
grant execute on function public.bingo_push_remove(text) to authenticated;

-- Quand un joueur valide une ou plusieurs cases, prévenir la fonction Edge (appel asynchrone via pg_net).
create extension if not exists pg_net with schema extensions;

create or replace function public.bingo__on_ticks() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_cells int[];
begin
  select array_agg(k::int) into v_cells from jsonb_object_keys(new.ticks) k
    where not (coalesce(old.ticks, '{}'::jsonb) ? k) and k ~ '^\d+$';
  if v_cells is null then return new; end if;
  -- personne d'autre n'a activé les notifications : rien à faire
  if not exists (
    select 1 from bingo_push_subs s
    where s.user_id in (select k.user_id from bingo_player_keys k join bingo_players p on p.id = k.player_id
                          where p.bingo_id = new.bingo_id and p.id <> new.id
                        union select a.user_id from bingo_admin_keys a where a.bingo_id = new.bingo_id)
      and s.user_id is distinct from (select user_id from bingo_player_keys where player_id = new.id)
      and not exists (select 1 from bingo_push_mutes m where m.user_id = s.user_id and m.bingo_id = new.bingo_id)
  ) then return new; end if;
  perform net.http_post(
    url := 'https://erfxhigzzbwejjihsopj.supabase.co/functions/v1/bingo-push',
    body := jsonb_build_object('player', new.id, 'cells', to_jsonb(v_cells)),
    headers := '{"Content-Type": "application/json"}'::jsonb,
    timeout_milliseconds := 5000);
  return new;
exception when others then
  return new; -- une notification ratée ne doit jamais empêcher de valider une case
end $$;
revoke all on function public.bingo__on_ticks() from public, anon, authenticated;

drop trigger if exists bingo_ticks_push on public.bingo_players;
create trigger bingo_ticks_push after update of ticks on public.bingo_players
  for each row when (new.ticks is distinct from old.ticks) execute function public.bingo__on_ticks();
