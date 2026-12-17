-- JMAP : schéma Supabase. À coller dans Supabase > SQL Editor > New query > Run.

-- Profils (1 ligne par utilisateur, créée automatiquement à l'inscription)
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default '',
  bio text not null default '' check (char_length(bio) <= 300),
  interests text[] not null default '{}',
  avatar_path text,                -- chemin dans le bucket « photos » (voir fin du fichier)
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
  photo_path text,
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

-- Photos : le chemin est stocké en base (« <user_id>/avatar-123.jpg »), jamais une URL :
-- un membre ne peut donc pas faire pointer sa photo vers un site extérieur.
alter table public.profiles add constraint avatar_dans_mon_dossier
  check (avatar_path is null or (avatar_path like id::text || '/%' and avatar_path not like '%..%'));

alter table public.activities add constraint photo_dans_mon_dossier
  check (photo_path is null or (photo_path like host_id::text || '/%' and photo_path not like '%..%'));

-- Bucket public en lecture (les photos s'affichent via leur URL), 5 Mo max, images seulement.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('photos', 'photos', true, 5242880, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;

-- Chaque membre n'écrit, ne liste et ne supprime que dans son propre dossier.
create policy "photos : je liste mon dossier" on storage.objects
  for select to authenticated
  using (bucket_id = 'photos' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "photos : j'ajoute dans mon dossier" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'photos' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "photos : je modifie mon dossier" on storage.objects
  for update to authenticated
  using (bucket_id = 'photos' and (storage.foldername(name))[1] = auth.uid()::text)
  with check (bucket_id = 'photos' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "photos : je supprime dans mon dossier" on storage.objects
  for delete to authenticated
  using (bucket_id = 'photos' and (storage.foldername(name))[1] = auth.uid()::text);

-- « J'aime » et commentaires publics (la discussion, elle, reste réservée aux participants)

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

-- Notifications : l'organisateur est prévenu quand quelqu'un aime, commente ou rejoint son activité.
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

-- Messages privés entre membres
--
-- Règles : on ne peut pas s'écrire à soi-même, ni écrire à quelqu'un qu'on a bloqué
-- ou qui nous a bloqué. Les messages ne sont pas supprimables par les membres
-- (ils restent disponibles pour la modération en cas de signalement).

create table public.direct_messages (
  id bigint generated always as identity primary key,
  sender_id uuid not null references public.profiles(id) on delete cascade,
  recipient_id uuid not null references public.profiles(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 1000),
  read_at timestamptz,
  created_at timestamptz not null default now(),
  check (sender_id <> recipient_id)
);
create index on public.direct_messages (sender_id, recipient_id, created_at);
create index on public.direct_messages (recipient_id, read_at);

alter table public.direct_messages enable row level security;

create policy "je lis mes messages privés" on public.direct_messages
  for select to authenticated
  using (sender_id = auth.uid() or recipient_id = auth.uid());

create policy "j'envoie un message privé" on public.direct_messages
  for insert to authenticated with check (
    sender_id = auth.uid()
    and not exists (
      select 1 from public.blocks b
      where (b.blocker_id = recipient_id and b.blocked_id = auth.uid())
         or (b.blocker_id = auth.uid() and b.blocked_id = recipient_id)
    )
  );

-- Le destinataire marque comme lu (seule la colonne read_at est modifiable).
create policy "je marque mes messages reçus comme lus" on public.direct_messages
  for update to authenticated
  using (recipient_id = auth.uid()) with check (recipient_id = auth.uid());
revoke update on public.direct_messages from authenticated, anon;
grant update (read_at) on public.direct_messages to authenticated;

-- Boîte de réception : dernière ligne de chaque conversation + nombre de non-lus.
-- « security invoker » : les règles ci-dessus s'appliquent (on ne voit que ses messages).
create function public.my_conversations()
returns table (
  peer_id uuid,
  last_body text,
  last_at timestamptz,
  last_from_me boolean,
  unread bigint
)
language sql stable security invoker set search_path = public as $$
  with mine as (
    select
      case when sender_id = auth.uid() then recipient_id else sender_id end as peer,
      body, created_at, sender_id = auth.uid() as from_me, read_at, recipient_id
    from direct_messages
    where sender_id = auth.uid() or recipient_id = auth.uid()
  )
  select distinct on (peer)
    peer, body, created_at, from_me,
    (select count(*) from mine m2
     where m2.peer = mine.peer and m2.recipient_id = auth.uid() and m2.read_at is null)
  from mine
  order by peer, created_at desc;
$$;
revoke all on function public.my_conversations() from public, anon;
grant execute on function public.my_conversations() to authenticated;

-- Temps réel : nouveaux messages et pastille des non-lus sans recharger.
alter publication supabase_realtime add table public.direct_messages;

-- Abonnements et stories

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

-- Messages vocaux (messages privés et commentaires)
--
-- Les fichiers audio sont dans un bucket PRIVÉ : on ne peut les écouter qu'avec un lien
-- temporaire, que Supabase ne délivre qu'aux personnes autorisées (les deux membres
-- d'une conversation privée ; tous les membres connectés pour un commentaire).

-- Messages privés : texte OU vocal (2 minutes max)
alter table public.direct_messages
  add column audio_path text
    check (audio_path is null or (audio_path like sender_id::text || '/%' and audio_path not like '%..%')),
  add column audio_seconds int check (audio_seconds is null or audio_seconds between 1 and 120);
alter table public.direct_messages drop constraint direct_messages_body_check;
alter table public.direct_messages add constraint direct_messages_body_check check (
  char_length(body) <= 1000 and (audio_path is not null or char_length(body) >= 1)
);

-- Commentaires : texte OU vocal
alter table public.activity_comments
  add column audio_path text
    check (audio_path is null or (audio_path like user_id::text || '/%' and audio_path not like '%..%')),
  add column audio_seconds int check (audio_seconds is null or audio_seconds between 1 and 120);
alter table public.activity_comments drop constraint activity_comments_body_check;
alter table public.activity_comments add constraint activity_comments_body_check check (
  char_length(body) <= 500 and (audio_path is not null or char_length(body) >= 1)
);

-- Bucket privé, 5 Mo max, formats audio des navigateurs et des téléphones
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('audio', 'audio', false, 5242880,
        array['audio/mp4', 'audio/aac', 'audio/m4a', 'audio/x-m4a', 'audio/webm', 'audio/ogg', 'audio/mpeg', 'audio/wav'])
on conflict (id) do nothing;

-- Écouter : l'auteur, ou quelqu'un qui a le droit de voir le message / commentaire
create policy "audio : écoute autorisée" on storage.objects
  for select to authenticated using (
    bucket_id = 'audio' and (
      (storage.foldername(name))[1] = auth.uid()::text
      or exists (select 1 from public.direct_messages m
                 where m.audio_path = storage.objects.name
                   and (m.sender_id = auth.uid() or m.recipient_id = auth.uid()))
      or exists (select 1 from public.activity_comments c
                 where c.audio_path = storage.objects.name)
    )
  );
create policy "audio : j'ajoute dans mon dossier" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'audio' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "audio : je supprime dans mon dossier" on storage.objects
  for delete to authenticated
  using (bucket_id = 'audio' and (storage.foldername(name))[1] = auth.uid()::text);

-- Temps réel pour les stories : le bandeau se met à jour dès qu'une story est publiée.
do $$ begin
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'stories') then
    alter publication supabase_realtime add table public.stories;
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- « Tu penses quoi de … ? » : avis anonymes sur les profils.
--
-- Anonyme pour les membres, pas pour la modération : l'auteur est enregistré
-- (author_id) mais n'est jamais renvoyé à l'app. Personne ne lit la table
-- directement : la lecture passe par profile_notes_for(), qui ne renvoie pas l'auteur.

create table public.profile_notes (
  id bigint generated always as identity primary key,
  profile_id uuid not null references public.profiles(id) on delete cascade,
  author_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  body text not null default '' check (char_length(body) <= 1000),
  -- Photo dans le bucket « notes », sous anon/ : le chemin ne contient pas l'auteur.
  photo_path text check (photo_path is null or (photo_path like 'anon/%' and photo_path not like '%..%')),
  created_at timestamptz not null default now(),
  check (char_length(btrim(body)) > 0 or photo_path is not null),
  check (author_id <> profile_id)
);
create index on public.profile_notes (profile_id, created_at desc);
create index on public.profile_notes (author_id, created_at desc);

alter table public.profile_notes enable row level security;

-- Anti-spam : 10 avis par heure maximum par auteur.
create function public.profile_note_quota_ok() returns boolean
language sql stable security definer set search_path = public as $$
  select count(*) < 10 from profile_notes
  where author_id = auth.uid() and created_at > now() - interval '1 hour';
$$;

-- Écrire : pas sur son propre profil, pas entre membres qui se sont bloqués.
create policy "j'écris un avis anonyme" on public.profile_notes
  for insert to authenticated with check (
    author_id = auth.uid()
    and profile_id <> auth.uid()
    and public.profile_note_quota_ok()
    and not exists (select 1 from public.blocks b
                    where (b.blocker_id = profile_id and b.blocked_id = auth.uid())
                       or (b.blocker_id = auth.uid() and b.blocked_id = profile_id))
  );
-- Aucune règle « select » : la table n'est pas lisible directement.

-- Lire les avis d'un profil, sans l'auteur.
create function public.profile_notes_for(p_profile uuid)
returns table (id bigint, body text, photo_path text, created_at timestamptz,
               mine boolean, can_delete boolean)
language sql stable security definer set search_path = public as $$
  select n.id, n.body, n.photo_path, n.created_at,
         n.author_id = auth.uid(),
         n.author_id = auth.uid() or n.profile_id = auth.uid()
  from profile_notes n
  where auth.uid() is not null and n.profile_id = p_profile
  order by n.created_at desc
  limit 200;
$$;
revoke execute on function public.profile_notes_for(uuid) from public, anon;
grant execute on function public.profile_notes_for(uuid) to authenticated;

-- Supprimer : le propriétaire du profil, ou l'auteur. Renvoie le chemin de la photo
-- pour que l'app l'efface du stockage.
create function public.delete_profile_note(p_id bigint) returns text
language plpgsql security definer set search_path = public as $$
declare v_photo text;
begin
  delete from profile_notes
  where id = p_id and (profile_id = auth.uid() or author_id = auth.uid())
  returning photo_path into v_photo;
  if not found then raise exception 'Avis introuvable'; end if;
  return v_photo;
end $$;
revoke execute on function public.delete_profile_note(bigint) from public, anon;
grant execute on function public.delete_profile_note(bigint) to authenticated;

-- Photos des avis : bucket public « notes », fichiers anonymes sous anon/.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('notes', 'notes', true, 5242880, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;

create policy "notes : j'ajoute une photo" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'notes' and (storage.foldername(name))[1] = 'anon');
create policy "notes : je vois mes fichiers" on storage.objects
  for select to authenticated
  using (bucket_id = 'notes' and owner_id = auth.uid()::text);
-- Suppression : par l'auteur du fichier, ou de toute photo qui n'est plus
-- rattachée à un avis (après suppression par le propriétaire du profil).
create policy "notes : je supprime" on storage.objects
  for delete to authenticated
  using (bucket_id = 'notes' and (
    owner_id = auth.uid()::text
    or not exists (select 1 from public.profile_notes n where n.photo_path = storage.objects.name)
  ));

-- Signalement d'un avis (la modération retrouve l'auteur avec cet identifiant).
alter table public.reports
  add column profile_note_id bigint references public.profile_notes(id) on delete set null;

-- Notification « Quelqu'un a écrit sur ton profil » (sans auteur).
alter table public.notifications alter column actor_id drop not null;
alter table public.notifications
  add column profile_note_id bigint references public.profile_notes(id) on delete cascade;
alter table public.notifications drop constraint notifications_type_check;
alter table public.notifications add constraint notifications_type_check
  check (type in ('like', 'comment', 'join', 'follow', 'new_activity', 'profile_note'));

create function public.notify_profile_note() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into notifications (user_id, actor_id, type, profile_note_id)
  values (new.profile_id, null, 'profile_note', new.id);
  return new;
end $$;
create trigger notify_profile_note after insert on public.profile_notes
  for each row execute function public.notify_profile_note();

-- ---------------------------------------------------------------------------
-- Identifiant unique (@pseudo) pour retrouver ses amis.
--
-- Chaque membre reçoit un identifiant généré à partir de son prénom
-- (ex. « khalid4821 »), qu'il peut changer dans son profil.
-- Format : 3 à 20 caractères, lettres minuscules, chiffres, « . » et « _ ».

alter table public.profiles add column username text;

-- Génère un identifiant libre à partir du prénom.
create function public.make_username(p_name text) returns text
language plpgsql set search_path = public as $$
declare
  base text;
  candidate text;
  tries int := 0;
begin
  base := lower(coalesce(p_name, ''));
  base := translate(base, 'àâäáãåçéèêëíìîïñóòôöõúùûüýÿ', 'aaaaaaceeeeiiiinooooouuuuyy');
  base := left(regexp_replace(base, '[^a-z0-9]', '', 'g'), 14);
  if char_length(base) < 3 then base := 'membre'; end if;
  loop
    candidate := base || lpad(floor(random() * 10000)::int::text, 4, '0');
    exit when not exists (select 1 from profiles where username = candidate);
    tries := tries + 1;
    if tries > 50 then
      candidate := base || floor(random() * 1000000)::int::text;
      exit;
    end if;
  end loop;
  return candidate;
end $$;

-- Identifiants pour les membres existants (un par un, pour éviter les doublons).
do $$
declare r record;
begin
  for r in select id, display_name from public.profiles where username is null loop
    update public.profiles set username = public.make_username(r.display_name) where id = r.id;
  end loop;
end $$;

alter table public.profiles alter column username set not null;
alter table public.profiles add constraint profiles_username_format
  check (username ~ '^[a-z0-9._]{3,20}$');
create unique index profiles_username_key on public.profiles (username);

-- Nouveaux membres : identifiant automatique.
create function public.set_default_username() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.username is null then
    new.username := public.make_username(new.display_name);
  end if;
  return new;
end $$;
create trigger set_default_username before insert on public.profiles
  for each row execute function public.set_default_username();

-- ---------------------------------------------------------------------------
-- Ville sur le profil.
alter table public.profiles
  add column city text not null default '' check (char_length(city) <= 100);

-- ---------------------------------------------------------------------------
-- Tags (@identifiant), partages en message privé et invitations aux salons vocaux.
-- ===================== Tags =====================
-- Écrire « @identifiant » dans un commentaire ou dans la description d'une
-- activité prévient le membre identifié (notification « mention »).

alter table public.notifications drop constraint notifications_type_check;
alter table public.notifications add constraint notifications_type_check
  check (type in ('like', 'comment', 'join', 'follow', 'new_activity', 'profile_note', 'mention'));

-- Identifiants cités dans un texte (10 au maximum, sans doublon).
-- Un point final (« @khalid. ») est ignoré.
create function public.mentioned_users(p_text text, p_author uuid)
returns setof uuid
language sql stable security definer set search_path = public as $$
  select p.id
  from profiles p
  where p.username in (
          select rtrim(lower(m[1]), '.')
          from regexp_matches(coalesce(p_text, ''), '@([A-Za-z0-9._]{3,21})', 'g') as m
          limit 10
        )
    and p.id <> p_author
    and not exists (
      select 1 from blocks b
      where (b.blocker_id = p.id and b.blocked_id = p_author)
         or (b.blocker_id = p_author and b.blocked_id = p.id)
    );
$$;
revoke all on function public.mentioned_users(text, uuid) from public, anon, authenticated;

create function public.notify_comment_mentions() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into notifications (user_id, actor_id, activity_id, type, comment_id)
  select u, new.user_id, new.activity_id, 'mention', new.id
  from mentioned_users(new.body, new.user_id) as u;
  return new;
end $$;
create trigger notify_comment_mentions after insert on public.activity_comments
  for each row execute function public.notify_comment_mentions();

create function public.notify_activity_mentions() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into notifications (user_id, actor_id, activity_id, type)
  select u, new.host_id, new.id, 'mention'
  from mentioned_users(new.description, new.host_id) as u
  where not exists (
    select 1 from notifications n
    where n.user_id = u and n.activity_id = new.id and n.type = 'mention' and n.comment_id is null
  );
  return new;
end $$;
create trigger notify_activity_mentions
  after insert or update of description on public.activities
  for each row execute function public.notify_activity_mentions();

-- ===================== Partage en message privé =====================
-- Un message privé peut contenir une activité, une story (comme sur Instagram)
-- ou une invitation à rejoindre un salon vocal.
-- shared_kind reste renseigné même si l'activité ou la story est supprimée
-- (le message affiche alors « n'est plus disponible »).

alter table public.direct_messages
  add column shared_kind text check (shared_kind in ('activity', 'story', 'voice')),
  add column activity_id uuid references public.activities(id) on delete set null,
  add column story_id bigint references public.stories(id) on delete set null,
  add column voice_room text check (voice_room is null or voice_room ~ '^[a-z]{2,20}$');

alter table public.direct_messages drop constraint direct_messages_body_check;
alter table public.direct_messages add constraint direct_messages_body_check check (
  char_length(body) <= 1000
  and (audio_path is not null or shared_kind is not null or char_length(body) >= 1)
);

-- Aperçu de la boîte de réception pour les vocaux et les partages.
create or replace function public.my_conversations()
returns table (
  peer_id uuid,
  last_body text,
  last_at timestamptz,
  last_from_me boolean,
  unread bigint
)
language sql stable security invoker set search_path = public as $$
  with mine as (
    select
      case when sender_id = auth.uid() then recipient_id else sender_id end as peer,
      case
        when char_length(body) > 0 then body
        when shared_kind = 'activity' then '📅 Activité partagée'
        when shared_kind = 'story' then '📸 Story partagée'
        when shared_kind = 'voice' then '🎧 Invitation au salon vocal'
        else ''
      end as body,
      created_at, sender_id = auth.uid() as from_me, read_at, recipient_id
    from direct_messages
    where sender_id = auth.uid() or recipient_id = auth.uid()
  )
  select distinct on (peer)
    peer, body, created_at, from_me,
    (select count(*) from mine m2
     where m2.peer = mine.peer and m2.recipient_id = auth.uid() and m2.read_at is null)
  from mine
  order by peer, created_at desc;
$$;
