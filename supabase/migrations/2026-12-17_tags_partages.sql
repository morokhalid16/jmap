-- Tags (@identifiant), partage d'une activité ou d'une story en message privé
-- et invitation à rejoindre un salon vocal.
-- À exécuter une fois dans Supabase > SQL Editor. Déjà inclus dans schema.sql.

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
