-- ============================================================
-- SWOUF - Alerte chien perdu par code postal
-- A coller dans Supabase -> SQL Editor -> New query -> Run
-- Aucun cout : reste dans le plan gratuit. Peut etre relance sans risque.
-- ============================================================

-- 1. Le choix "Alertes chien perdu dans mon code postal" est garde dans le profil
--    (allume par defaut ; le code postal et le pays y sont deja)
alter table public.profiles add column if not exists notif_lost boolean not null default true;

-- 2. Les alertes
create table if not exists public.lost_alerts (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null default auth.uid() references auth.users(id) on delete cascade,
  dog_name    text not null check (char_length(btrim(dog_name)) between 1 and 60),
  breed       text check (char_length(breed) <= 80),
  country     text not null check (country ~ '^[A-Z]{2}$'),
  zip         text not null check (zip ~ '^[0-9]{4,5}$'),
  place       text check (char_length(place) <= 120),
  lost_on     date not null default current_date,
  description text check (char_length(description) <= 600),
  tel         text check (char_length(tel) <= 30),
  photo       text check (char_length(photo) <= 300),
  active      boolean not null default true,
  notified_at timestamptz,
  created_at  timestamptz not null default now(),
  expires_at  timestamptz not null default (now() + interval '30 days')
);
create index if not exists lost_alerts_zip_idx  on public.lost_alerts (country, zip) where active;
create index if not exists lost_alerts_user_idx on public.lost_alerts (user_id, created_at desc);

-- 3. Protection contre les abus : 3 alertes maximum par personne et par 24 heures,
--    et la date de fin ne peut pas etre allongee
create or replace function public.lost_alerts_guard() returns trigger
language plpgsql security definer set search_path = '' as $fn$
begin
  if tg_op = 'INSERT' then
    if (select count(*) from public.lost_alerts
        where user_id = new.user_id and created_at > now() - interval '24 hours') >= 3 then
      raise exception 'Trop d''alertes en 24 heures';
    end if;
    new.created_at := now();
    new.expires_at := now() + interval '30 days';
    new.notified_at := null;
    new.active := true;
  end if;
  return new;
end $fn$;
drop trigger if exists lost_alerts_guard on public.lost_alerts;
create trigger lost_alerts_guard before insert on public.lost_alerts
  for each row execute function public.lost_alerts_guard();

-- 4. Regles d'acces
alter table public.lost_alerts enable row level security;
drop policy if exists "alertes : lire les actives"    on public.lost_alerts;
drop policy if exists "alertes : lire les siennes"    on public.lost_alerts;
drop policy if exists "alertes : ajouter les siennes" on public.lost_alerts;
drop policy if exists "alertes : arreter les siennes" on public.lost_alerts;
drop policy if exists "alertes : gerer (admin)"       on public.lost_alerts;
-- tout le monde lit les alertes actives et pas encore expirees
create policy "alertes : lire les actives" on public.lost_alerts for select to anon, authenticated
  using (active and expires_at > now());
-- chacun voit aussi ses propres alertes
create policy "alertes : lire les siennes" on public.lost_alerts for select to authenticated
  using (user_id = auth.uid());
-- une personne connectee ajoute ses propres alertes
create policy "alertes : ajouter les siennes" on public.lost_alerts for insert to authenticated
  with check (user_id = auth.uid());
-- ... et peut les arreter (chien retrouve)
create policy "alertes : arreter les siennes" on public.lost_alerts for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
-- l'administratrice peut tout gerer
create policy "alertes : gerer (admin)" on public.lost_alerts for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

revoke all on public.lost_alerts from anon, authenticated;
grant select on public.lost_alerts to anon, authenticated;
grant insert (dog_name, breed, country, zip, place, lost_on, description, tel, photo) on public.lost_alerts to authenticated;
grant update (active) on public.lost_alerts to authenticated;
grant delete on public.lost_alerts to authenticated;

-- 5. Le dossier photos "perdus" : photo de l'affiche, visible par tous, 500 Ko maximum.
--    Chacun range ses photos dans son propre sous-dossier ; l'administratrice peut tout supprimer.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('perdus', 'perdus', true, 512000, array['image/jpeg','image/webp','image/png'])
on conflict (id) do update set public = true, file_size_limit = 512000, allowed_mime_types = array['image/jpeg','image/webp','image/png'];

drop policy if exists "photos perdus : voir les siennes"      on storage.objects;
drop policy if exists "photos perdus : ajouter les siennes"   on storage.objects;
drop policy if exists "photos perdus : supprimer les siennes" on storage.objects;
drop policy if exists "photos perdus : gerer (admin)"         on storage.objects;
create policy "photos perdus : voir les siennes" on storage.objects for select to authenticated
  using (bucket_id = 'perdus' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "photos perdus : ajouter les siennes" on storage.objects for insert to authenticated
  with check (bucket_id = 'perdus' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "photos perdus : supprimer les siennes" on storage.objects for delete to authenticated
  using (bucket_id = 'perdus' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "photos perdus : gerer (admin)" on storage.objects for all to authenticated
  using (bucket_id = 'perdus' and public.is_admin()) with check (bucket_id = 'perdus' and public.is_admin());

select 'ok' as resultat, (select count(*) from public.lost_alerts) as alertes;
