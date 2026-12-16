-- Messages vocaux dans les messages privés et les commentaires.
-- À exécuter UNE fois (SQL Editor > New query > Run). Déjà inclus dans schema.sql.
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
