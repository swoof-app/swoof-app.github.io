-- ============================================================
-- SWOUF - Boutiques partenaires (encodees par l'administratrice)
-- A coller dans Supabase -> SQL Editor -> New query -> Run
-- Aucun cout : reste dans le plan gratuit. Peut etre relance sans risque.
-- Tout le monde peut LIRE seulement les boutiques publiees.
-- Seule l'administratrice (public.is_admin()) cree, modifie, supprime.
-- ============================================================

-- 1. La table des boutiques
create table if not exists public.boutiques (
  id                  uuid primary key default gen_random_uuid(),
  nom                 text not null check (char_length(btrim(nom)) between 1 and 80),
  slogan              text check (char_length(slogan) <= 160),
  logo                text check (char_length(logo) <= 300),
  photo_principale    text check (char_length(photo_principale) <= 300),
  physique            boolean not null default false,
  en_ligne            boolean not null default false,
  adresse_rue         text check (char_length(adresse_rue) <= 120),
  code_postal         text check (code_postal ~ '^[0-9]{4,5}$'),
  ville               text check (char_length(ville) <= 80),
  pays                text check (pays in ('BE', 'FR')),
  zone_livraison      text check (char_length(zone_livraison) <= 120),
  chien               boolean not null default false,
  chat                boolean not null default false,
  instagram           text check (instagram ~ '^https?://' and char_length(instagram) <= 300),
  facebook            text check (facebook  ~ '^https?://' and char_length(facebook)  <= 300),
  site_web            text check (site_web  ~ '^https?://' and char_length(site_web)  <= 300),
  telephone           text check (telephone ~ '^[+0-9 ./()-]{6,25}$'),
  mot_boutique        text check (char_length(mot_boutique) <= 1500),
  marque_maison_nom   text check (char_length(marque_maison_nom) <= 80),
  marque_maison_texte text check (char_length(marque_maison_texte) <= 800),
  categories          text[] not null default '{}' check (categories <@ array['alimentation','friandises','accessoires','couchage','jouets','hygiene','vetements','voyage','fait_main']::text[]),
  pourquoi_swouf      text check (char_length(pourquoi_swouf) <= 800),
  photos_lieu         text[] not null default '{}' check (cardinality(photos_lieu) <= 3),
  publiee             boolean not null default false,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  constraint boutiques_type   check (physique or en_ligne),
  constraint boutiques_animal check (chien or chat),
  constraint boutiques_adresse check (not physique or (
    char_length(btrim(coalesce(adresse_rue, ''))) > 0 and code_postal is not null
    and char_length(btrim(coalesce(ville, ''))) > 0 and pays is not null))
);
create index if not exists boutiques_publiee_idx on public.boutiques (publiee);

-- 2. Date de modification mise a jour automatiquement
create or replace function public.boutiques_touch() returns trigger
language plpgsql set search_path = '' as $fn$
begin
  new.updated_at := now();
  if tg_op = 'INSERT' then new.created_at := now(); end if;
  return new;
end $fn$;
drop trigger if exists boutiques_touch on public.boutiques;
create trigger boutiques_touch before insert or update on public.boutiques
  for each row execute function public.boutiques_touch();

-- 3. Regles d'acces
alter table public.boutiques enable row level security;
drop policy if exists "boutiques : lire les publiees" on public.boutiques;
drop policy if exists "boutiques : gerer (admin)"     on public.boutiques;
create policy "boutiques : lire les publiees" on public.boutiques for select to anon, authenticated
  using (publiee);
create policy "boutiques : gerer (admin)" on public.boutiques for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

revoke all on public.boutiques from anon, authenticated;
grant select on public.boutiques to anon, authenticated;
grant insert, update, delete on public.boutiques to authenticated;

-- 4. Le dossier photos "boutiques" : visibles par tous (pour l'app), 500 Ko maximum, images uniquement
--    Seule l'administratrice peut ajouter, remplacer ou supprimer des fichiers.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('boutiques', 'boutiques', true, 512000, array['image/webp','image/jpeg','image/png'])
on conflict (id) do update set public = true, file_size_limit = 512000, allowed_mime_types = array['image/webp','image/jpeg','image/png'];

drop policy if exists "photos boutiques : voir (admin)"      on storage.objects;
drop policy if exists "photos boutiques : ajouter (admin)"   on storage.objects;
drop policy if exists "photos boutiques : remplacer (admin)" on storage.objects;
drop policy if exists "photos boutiques : supprimer (admin)" on storage.objects;
create policy "photos boutiques : voir (admin)" on storage.objects for select to authenticated
  using (bucket_id = 'boutiques' and public.is_admin());
create policy "photos boutiques : ajouter (admin)" on storage.objects for insert to authenticated
  with check (bucket_id = 'boutiques' and public.is_admin());
create policy "photos boutiques : remplacer (admin)" on storage.objects for update to authenticated
  using (bucket_id = 'boutiques' and public.is_admin()) with check (bucket_id = 'boutiques' and public.is_admin());
create policy "photos boutiques : supprimer (admin)" on storage.objects for delete to authenticated
  using (bucket_id = 'boutiques' and public.is_admin());

-- 5. Premier exemple : Pet's Factory, en brouillon (ajoutee une seule fois)
insert into public.boutiques (nom, slogan, physique, en_ligne, adresse_rue, code_postal, ville, pays, chien, chat,
  instagram, facebook, site_web, mot_boutique, marque_maison_nom, marque_maison_texte, categories, pourquoi_swouf, publiee)
select E'Pet\'s Factory', E'Bien-\u00eatre, style & amour animalier\u2026 tout commence ici.', true, false, E'Chauss\u00e9e de Tubize 45', '1420', E'Braine-l\'Alleud', 'BE', true, true,
  E'https://www.instagram.com/petsfactoryshop/', E'https://www.facebook.com/petsfactoryshop/', E'https://petsfactory.be/', E'Pet\'s Factory est n\u00e9e d\'une passion pour les animaux. Chaque produit est s\u00e9lectionn\u00e9 avec soin\u00a0: on ne propose que ce qu\'on utiliserait pour nos propres compagnons. Notre \u00e9quipe est l\u00e0 pour te conseiller selon les besoins de ton animal.', E'Croquettes Just Good', E'65\u00a0% de viande, dont 35\u00a0% de viande fra\u00eeche. Sans c\u00e9r\u00e9ales, sans antibiotiques, cuites \u00e0 basse temp\u00e9rature, avec une viande tra\u00e7able.',
  array['alimentation','friandises','accessoires','jouets','hygiene'], E'Une vraie boutique de quartier, une \u00e9quipe qui prend le temps de conseiller, et une marque maison transparente sur ce qu\'il y a dans la gamelle.', false
where not exists (select 1 from public.boutiques where nom = E'Pet\'s Factory');

select nom, ville, publiee from public.boutiques order by created_at;
