-- Bingo entre amis : base de données Supabase
-- Tout est préfixé « bingo_ » : peut s'installer dans un projet Supabase existant sans toucher au reste.
-- À coller une seule fois dans Supabase > SQL Editor > New query, puis « Run ».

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
  insert into bingo_admin_keys(bingo_id, key) values (v_id, v_key);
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
  if (select count(*) from bingo_players where bingo_id = p_bingo) >= 50 then raise exception 'bingo complet'; end if;
  insert into bingo_players(bingo_id, name) values (p_bingo, btrim(p_name)) returning id into v_pid;
  insert into bingo_player_keys(player_id, secret) values (v_pid, v_secret);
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
  -- un jour de marge pour les fuseaux horaires
  if current_date < (c->>'start')::date - 1 or current_date > (c->>'end')::date + 1 then
    raise exception 'hors des dates du bingo';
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

revoke all on function public.bingo__token() from public, anon, authenticated;
revoke all on function public.bingo__check_config(jsonb) from public, anon, authenticated;
grant execute on function public.bingo_create(jsonb) to anon, authenticated;
grant execute on function public.bingo_update(text, text, jsonb) to anon, authenticated;
grant execute on function public.bingo_delete(text, text) to anon, authenticated;
grant execute on function public.bingo_join(text, text) to anon, authenticated;
grant execute on function public.bingo_set_ticks(uuid, text, jsonb) to anon, authenticated;
grant execute on function public.bingo_remove_player(text, text, uuid) to anon, authenticated;

-- Classement en direct
do $$ begin
  alter publication supabase_realtime add table public.bingo_players;
exception when duplicate_object then null; end $$;
do $$ begin
  alter publication supabase_realtime add table public.bingo_games;
exception when duplicate_object then null; end $$;
