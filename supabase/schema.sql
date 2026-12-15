-- JMAP : schéma Supabase. À coller dans Supabase > SQL Editor > New query > Run.

-- Profils (1 ligne par utilisateur, créée automatiquement à l'inscription)
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default '',
  bio text not null default '' check (char_length(bio) <= 300),
  interests text[] not null default '{}',
  avatar_url text,
  terms_version text,              -- version des conditions acceptée à l'inscription
  terms_accepted_at timestamptz,
  created_at timestamptz not null default now()
);

create function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, display_name, terms_version, terms_accepted_at)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'display_name', ''),
    new.raw_user_meta_data->>'terms_version',
    case when new.raw_user_meta_data ? 'terms_version' then now() end
  );
  return new;
end $$;

create trigger on_auth_user_created
after insert on auth.users
for each row execute function public.handle_new_user();

-- Activités (libres : foot, verre après le travail, balade...)
create table public.activities (
  id uuid primary key default gen_random_uuid(),
  host_id uuid not null references public.profiles(id) on delete cascade,
  title text not null check (char_length(title) between 3 and 100),
  description text not null default '' check (char_length(description) <= 1000),
  place_name text not null,
  city text not null,
  lat double precision,
  lng double precision,
  starts_at timestamptz not null,
  max_participants int check (max_participants is null or max_participants >= 2),
  created_at timestamptz not null default now()
);
create index on public.activities (city, starts_at);

-- Participants
create table public.participants (
  activity_id uuid references public.activities(id) on delete cascade,
  user_id uuid references public.profiles(id) on delete cascade,
  joined_at timestamptz not null default now(),
  primary key (activity_id, user_id)
);

-- Messages (discussion d'une activité)
create table public.messages (
  id bigint generated always as identity primary key,
  activity_id uuid not null references public.activities(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 1000),
  created_at timestamptz not null default now()
);
create index on public.messages (activity_id, created_at);

-- Blocages et signalements (obligatoires pour Apple et Google)
create table public.blocks (
  blocker_id uuid references public.profiles(id) on delete cascade,
  blocked_id uuid references public.profiles(id) on delete cascade,
  primary key (blocker_id, blocked_id)
);

create table public.reports (
  id bigint generated always as identity primary key,
  reporter_id uuid not null references public.profiles(id) on delete cascade,
  reported_user_id uuid references public.profiles(id) on delete set null,
  activity_id uuid references public.activities(id) on delete set null,
  reason text not null check (char_length(reason) <= 500),
  created_at timestamptz not null default now()
);

-- Sécurité (Row Level Security) : rien n'est accessible sans règle explicite.
alter table public.profiles enable row level security;
alter table public.activities enable row level security;
alter table public.participants enable row level security;
alter table public.messages enable row level security;
alter table public.blocks enable row level security;
alter table public.reports enable row level security;

create policy "profils lisibles par les connectés" on public.profiles
  for select to authenticated using (
    not exists (select 1 from public.blocks b
                where b.blocker_id = profiles.id and b.blocked_id = auth.uid())
  );
create policy "je modifie mon profil" on public.profiles
  for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

create policy "activités lisibles par les connectés" on public.activities
  for select to authenticated using (
    not exists (select 1 from public.blocks b
                where b.blocker_id = activities.host_id and b.blocked_id = auth.uid())
  );
create policy "je crée mes activités" on public.activities
  for insert to authenticated with check (host_id = auth.uid());
create policy "je modifie mes activités" on public.activities
  for update to authenticated using (host_id = auth.uid()) with check (host_id = auth.uid());
create policy "je supprime mes activités" on public.activities
  for delete to authenticated using (host_id = auth.uid());

create policy "participants lisibles par les connectés" on public.participants
  for select to authenticated using (true);
create policy "je rejoins une activité" on public.participants
  for insert to authenticated with check (user_id = auth.uid());
create policy "je quitte une activité" on public.participants
  for delete to authenticated using (user_id = auth.uid());

-- Messages : visibles et envoyables seulement par les participants et l'organisateur
create policy "messages lisibles par les membres" on public.messages
  for select to authenticated using (
    exists (select 1 from public.participants p
            where p.activity_id = messages.activity_id and p.user_id = auth.uid())
    or exists (select 1 from public.activities a
               where a.id = messages.activity_id and a.host_id = auth.uid())
  );
create policy "j'écris dans mes activités" on public.messages
  for insert to authenticated with check (
    user_id = auth.uid() and (
      exists (select 1 from public.participants p
              where p.activity_id = messages.activity_id and p.user_id = auth.uid())
      or exists (select 1 from public.activities a
                 where a.id = messages.activity_id and a.host_id = auth.uid())
    )
  );

create policy "je gère mes blocages" on public.blocks
  for all to authenticated using (blocker_id = auth.uid()) with check (blocker_id = auth.uid());

create policy "je crée un signalement" on public.reports
  for insert to authenticated with check (reporter_id = auth.uid());

-- Limite de places : refuse l'inscription si l'activité est pleine
create function public.check_capacity() returns trigger
language plpgsql security definer set search_path = public as $$
declare cap int; n int;
begin
  select max_participants into cap from activities where id = new.activity_id;
  select count(*) into n from participants where activity_id = new.activity_id;
  if cap is not null and n + 1 >= cap then  -- +1 = l'organisateur
    raise exception 'Activité complète';
  end if;
  return new;
end $$;

create trigger participants_capacity
before insert on public.participants
for each row execute function public.check_capacity();

-- Suppression de compte (exigée par Apple) : l'utilisateur supprime son propre compte
create function public.delete_my_account() returns void
language sql security definer set search_path = public, auth as $$
  delete from auth.users where id = auth.uid();
$$;
revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;

-- Temps réel pour la discussion : diffuse les nouveaux messages aux membres connectés
-- (les règles RLS ci-dessus s'appliquent aussi au temps réel).
alter publication supabase_realtime add table public.messages;
