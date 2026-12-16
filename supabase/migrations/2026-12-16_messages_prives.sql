-- Messages privés entre membres. À exécuter UNE fois (SQL Editor > New query > Run).
-- Déjà inclus dans schema.sql.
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
