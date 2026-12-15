-- « J'aime » et commentaires publics sur les activités.
-- À exécuter UNE fois (SQL Editor > New query > Run). Déjà inclus dans schema.sql.
--
-- Différence avec la discussion : les commentaires sont visibles par tous les membres
-- (questions avant de s'inscrire), la discussion reste réservée aux participants.

create table public.activity_likes (
  activity_id uuid references public.activities(id) on delete cascade,
  user_id uuid references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (activity_id, user_id)
);

create table public.activity_comments (
  id bigint generated always as identity primary key,
  activity_id uuid not null references public.activities(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 500),
  created_at timestamptz not null default now()
);
create index on public.activity_comments (activity_id, created_at);

alter table public.activity_likes enable row level security;
alter table public.activity_comments enable row level security;

create policy "likes lisibles par les connectés" on public.activity_likes
  for select to authenticated using (true);
create policy "j'aime une activité" on public.activity_likes
  for insert to authenticated with check (user_id = auth.uid());
create policy "je retire mon j'aime" on public.activity_likes
  for delete to authenticated using (user_id = auth.uid());

-- Un membre qui m'a bloqué ne voit pas mes commentaires (comme pour le profil).
create policy "commentaires lisibles par les connectés" on public.activity_comments
  for select to authenticated using (
    not exists (select 1 from public.blocks b
                where b.blocker_id = activity_comments.user_id and b.blocked_id = auth.uid())
  );
-- On ne peut commenter qu'une activité qu'on voit (donc pas celle de quelqu'un qui nous a bloqué).
create policy "je commente" on public.activity_comments
  for insert to authenticated with check (
    user_id = auth.uid()
    and exists (select 1 from public.activities a where a.id = activity_comments.activity_id)
  );
-- Je supprime mes commentaires ; l'organisateur peut supprimer ceux de son activité.
create policy "je supprime un commentaire" on public.activity_comments
  for delete to authenticated using (
    user_id = auth.uid()
    or exists (select 1 from public.activities a
               where a.id = activity_comments.activity_id and a.host_id = auth.uid())
  );
