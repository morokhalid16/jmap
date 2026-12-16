-- Notifications : l'organisateur est prévenu quand quelqu'un aime, commente ou rejoint
-- son activité. À exécuter UNE fois (SQL Editor > New query > Run). Déjà inclus dans schema.sql.
--
-- Les notifications sont créées par des triggers côté base : un membre ne peut pas
-- en fabriquer pour quelqu'un d'autre.

create table public.notifications (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,   -- destinataire
  actor_id uuid not null references public.profiles(id) on delete cascade,  -- auteur de l'action
  activity_id uuid not null references public.activities(id) on delete cascade,
  type text not null check (type in ('like', 'comment', 'join')),
  comment_id bigint references public.activity_comments(id) on delete cascade,
  read_at timestamptz,
  created_at timestamptz not null default now()
);
create index on public.notifications (user_id, created_at desc);

alter table public.notifications enable row level security;

create policy "je vois mes notifications" on public.notifications
  for select to authenticated using (user_id = auth.uid());
create policy "je marque mes notifications comme lues" on public.notifications
  for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy "je supprime mes notifications" on public.notifications
  for delete to authenticated using (user_id = auth.uid());
-- Seule la colonne read_at est modifiable par l'utilisateur.
revoke update on public.notifications from authenticated, anon;
grant update (read_at) on public.notifications to authenticated;

-- Crée la notification pour l'organisateur (sauf s'il agit lui-même ou a bloqué l'auteur).
create function public.notify_host() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  host uuid;
  kind text := tg_argv[0];
begin
  select host_id into host from activities where id = new.activity_id;
  if host is null or host = new.user_id then
    return new;
  end if;
  if exists (select 1 from blocks where blocker_id = host and blocked_id = new.user_id) then
    return new;
  end if;
  insert into notifications (user_id, actor_id, activity_id, type, comment_id)
  values (
    host, new.user_id, new.activity_id, kind,
    case when kind = 'comment' then (to_jsonb(new)->>'id')::bigint end
  );
  return new;
end $$;

-- Retire la notification quand l'action est annulée (je n'aime plus, je quitte).
create function public.unnotify_host() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  delete from notifications
  where type = tg_argv[0] and actor_id = old.user_id and activity_id = old.activity_id;
  return old;
end $$;

create trigger notify_like after insert on public.activity_likes
  for each row execute function public.notify_host('like');
create trigger unnotify_like after delete on public.activity_likes
  for each row execute function public.unnotify_host('like');

create trigger notify_comment after insert on public.activity_comments
  for each row execute function public.notify_host('comment');
-- (un commentaire supprimé supprime sa notification grâce à « on delete cascade »)

create trigger notify_join after insert on public.participants
  for each row execute function public.notify_host('join');
create trigger unnotify_join after delete on public.participants
  for each row execute function public.unnotify_host('join');

-- Temps réel : la pastille de la cloche se met à jour sans recharger.
alter publication supabase_realtime add table public.notifications;
