-- « Tu penses quoi de … ? » : avis anonymes sur les profils (texte et/ou photo).
-- À exécuter dans Supabase > SQL Editor. Déjà inclus dans schema.sql.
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
