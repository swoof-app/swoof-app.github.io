-- ============================================================
-- SWOUF - Heure des rappels (partie 1 sur 2)
-- A coller dans Supabase -> SQL Editor -> New query -> Run
-- Aucun cout. Peut etre relance sans risque. Ne change encore rien aux envois.
-- Chaque rappel recoit son heure d'envoi, en minutes apres minuit, heure de Bruxelles :
--   480 = 8 h (par defaut)   690 = 11 h 30 (traitement "Midi")   1020 = 17 h (traitement "Soir")
-- ============================================================

alter table public.reminders add column if not exists slot smallint not null default 480;
alter table public.reminders drop constraint if exists reminders_slot_check;
alter table public.reminders add constraint reminders_slot_check check (slot between 0 and 1439);

-- l'app peut indiquer l'heure du rappel quand elle l'enregistre
grant insert (slot) on public.reminders to authenticated;

select count(*) as rappels, min(slot) as heure_min, max(slot) as heure_max from public.reminders;
