-- Photos de profil et d'activité. À exécuter UNE fois (SQL Editor > New query > Run).
-- Déjà inclus dans schema.sql pour une nouvelle base.

-- En base on stocke le chemin du fichier (« <user_id>/avatar-123.jpg »), jamais une URL :
-- un membre ne peut donc pas faire pointer sa photo vers un site extérieur.
alter table public.profiles rename column avatar_url to avatar_path;
alter table public.profiles add constraint avatar_dans_mon_dossier
  check (avatar_path is null or (avatar_path like id::text || '/%' and avatar_path not like '%..%'));

alter table public.activities add column if not exists photo_path text;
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
