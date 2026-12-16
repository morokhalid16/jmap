-- Identifiant unique (@pseudo) pour retrouver ses amis.
-- À exécuter dans Supabase > SQL Editor. Déjà inclus dans schema.sql.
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
