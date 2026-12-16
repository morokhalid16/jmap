-- Abonnements (suivre un membre) et stories (photos visibles 24 h).
-- À exécuter UNE fois, APRÈS 2026-12-16_notifications.sql. Déjà inclus dans schema.sql.

-- ===================== Abonnements =====================

create table public.follows (
  follower_id uuid references public.profiles(id) on delete cascade,
  followed_id uuid references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (follower_id, followed_id),
  check (follower_id <> followed_id)
);
create index on public.follows (followed_id);

alter table public.follows enable row level security;

create policy "abonnements lisibles par les connectés" on public.follows
  for select to authenticated using (true);
create policy "je suis un membre" on public.follows
  for insert to authenticated with check (
    follower_id = auth.uid()
    and not exists (
      select 1 from public.blocks b
      where (b.blocker_id = followed_id and b.blocked_id = auth.uid())
         or (b.blocker_id = auth.uid() and b.blocked_id = followed_id)
    )
  );
create policy "je ne suis plus un membre" on public.follows
  for delete to authenticated using (follower_id = auth.uid());

-- Bloquer quelqu'un supprime les abonnements dans les deux sens.
create function public.unfollow_on_block() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  delete from follows
  where (follower_id = new.blocker_id and followed_id = new.blocked_id)
     or (follower_id = new.blocked_id and followed_id = new.blocker_id);
  return new;
end $$;
create trigger unfollow_on_block after insert on public.blocks
  for each row execute function public.unfollow_on_block();

-- Notifications « X te suit » et « X a publié une activité » (pour ses abonnés).
alter table public.notifications alter column activity_id drop not null;
alter table public.notifications drop constraint notifications_type_check;
alter table public.notifications add constraint notifications_type_check
  check (type in ('like', 'comment', 'join', 'follow', 'new_activity'));

create function public.notify_follow() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into notifications (user_id, actor_id, type)
  values (new.followed_id, new.follower_id, 'follow');
  return new;
end $$;
create trigger notify_follow after insert on public.follows
  for each row execute function public.notify_follow();

create function public.unnotify_follow() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  delete from notifications
  where type = 'follow' and user_id = old.followed_id and actor_id = old.follower_id;
  return old;
end $$;
create trigger unnotify_follow after delete on public.follows
  for each row execute function public.unnotify_follow();

create function public.notify_followers_new_activity() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into notifications (user_id, actor_id, activity_id, type)
  select f.follower_id, new.host_id, new.id, 'new_activity'
  from follows f
  where f.followed_id = new.host_id;
  return new;
end $$;
create trigger notify_followers_new_activity after insert on public.activities
  for each row execute function public.notify_followers_new_activity();

-- ===================== Stories =====================

create table public.stories (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  photo_path text not null
    check (photo_path like user_id::text || '/%' and photo_path not like '%..%'),
  caption text not null default '' check (char_length(caption) <= 200),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '24 hours'
);
create index on public.stories (expires_at);
create index on public.stories (user_id, created_at);

-- La durée de vie est fixée par la base (impossible de publier une story « éternelle »).
create function public.story_lifetime() returns trigger
language plpgsql as $$
begin
  new.created_at := now();
  new.expires_at := now() + interval '24 hours';
  return new;
end $$;
create trigger story_lifetime before insert on public.stories
  for each row execute function public.story_lifetime();

alter table public.stories enable row level security;

-- Visibles 24 h, sauf pour un membre bloqué par l'auteur ; l'auteur voit toujours les siennes.
create policy "stories visibles" on public.stories
  for select to authenticated using (
    user_id = auth.uid()
    or (
      expires_at > now()
      and not exists (select 1 from public.blocks b
                      where b.blocker_id = stories.user_id and b.blocked_id = auth.uid())
    )
  );
create policy "je publie une story" on public.stories
  for insert to authenticated with check (user_id = auth.uid());
create policy "je supprime ma story" on public.stories
  for delete to authenticated using (user_id = auth.uid());

-- Qui a vu quelle story (pour « Vu par N » et l'anneau grisé).
create table public.story_views (
  story_id bigint references public.stories(id) on delete cascade,
  viewer_id uuid references public.profiles(id) on delete cascade,
  viewed_at timestamptz not null default now(),
  primary key (story_id, viewer_id)
);

alter table public.story_views enable row level security;

create policy "je vois mes vues et les vues de mes stories" on public.story_views
  for select to authenticated using (
    viewer_id = auth.uid()
    or exists (select 1 from public.stories s
               where s.id = story_views.story_id and s.user_id = auth.uid())
  );
create policy "j'enregistre ma vue" on public.story_views
  for insert to authenticated with check (viewer_id = auth.uid());
