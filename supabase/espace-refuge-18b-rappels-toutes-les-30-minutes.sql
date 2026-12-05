-- ============================================================
-- SWOUF - Heure des rappels (partie 2 sur 2)
-- A coller dans Supabase -> SQL Editor -> New query -> Run
-- Aucun cout. Peut etre relance sans risque.
-- La fonction "notifications" (action=send) est lancee toutes les 30 minutes au lieu d'une fois par matin.
-- Elle n'envoie que les rappels dont l'heure est arrivee (8 h, 11 h 30, 17 h, heure de Bruxelles) :
-- personne ne recoit une notification toutes les 30 minutes.
-- ============================================================

select cron.alter_job(jobid, schedule := '0,30 * * * *')
from cron.job
where command ilike '%notifications%' and command ilike '%action=send%';

-- verification : la tache doit maintenant afficher "0,30 * * * *"
select jobid, jobname, schedule, active,
       (command ilike '%action=send%') as envoie_les_rappels
from cron.job
order by jobid;
