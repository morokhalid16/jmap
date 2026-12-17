-- Ville sur le profil (affichée sur le profil et les suggestions d'amis).
-- À exécuter dans Supabase > SQL Editor. Déjà inclus dans schema.sql.

alter table public.profiles
  add column city text not null default '' check (char_length(city) <= 100);
