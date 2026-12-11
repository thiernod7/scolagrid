-- 052 : la synchronisation envoie les élèves classe par classe.
--
-- Un compte limité à des cycles (principal) ou un enseignant recevait chaque élève
-- dans son propre « paquet » de synchronisation : un paquet par élève et par sorte
-- de données (fiche, photo, historique, parents, appréciations…) et un par épreuve.
-- Au-delà de 1000 paquets, le serveur refusait la connexion (Billo École, 177 élèves).
--
-- Désormais chaque ligne porte ses classes, tenues à jour par le serveur :
--  - « classes » (liste JSON des classes où l'élève est ou a été inscrit) sur la fiche
--    de l'élève et ce qui en dépend ; pour un parent, les classes de ses enfants ;
--  - « classe_id » et « service » (classe|matière) sur les notes, d'après l'épreuve.
-- Les règles de synchronisation rangent alors ces lignes dans un paquet par classe.
-- Rien ne change pour ce que chacun voit : mêmes élèves, mêmes notes.

-- Les colonnes -----------------------------------------------------------------------------
alter table public.eleves add column classes text not null default '[]';
alter table public.photos_eleves add column classes text not null default '[]';
alter table public.historique_eleves add column classes text not null default '[]';
alter table public.impressions_documents add column classes text not null default '[]';
alter table public.eleves_contacts add column classes text not null default '[]';
alter table public.appreciations add column classes text not null default '[]';
alter table public.decisions_annee add column classes text not null default '[]';
alter table public.contacts add column classes text not null default '[]';
alter table public.notes add column classe_id uuid, add column service text not null default '';
alter table public.notes_historique add column classe_id uuid, add column service text not null default '';

-- Les classes d'un élève, d'un parent ----------------------------------------------------------
create or replace function scolagrid.classes_eleve(eleve uuid) returns text
language sql stable security definer set search_path = '' as $$
  select coalesce((select jsonb_agg(c order by c)::text
                   from (select distinct classe_id::text as c from public.inscriptions where eleve_id = eleve) x), '[]')
$$;
create or replace function scolagrid.classes_contact(contact uuid) returns text
language sql stable security definer set search_path = '' as $$
  select coalesce((select jsonb_agg(c order by c)::text
                   from (select distinct i.classe_id::text as c from public.eleves_contacts ec
                         join public.inscriptions i on i.eleve_id = ec.eleve_id where ec.contact_id = contact) x), '[]')
$$;
revoke all on function scolagrid.classes_eleve(uuid), scolagrid.classes_contact(uuid) from public;

-- À l'écriture d'une ligne : ses classes sont calculées par le serveur (jamais par l'app).
create or replace function scolagrid.portee_fiche() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  new.classes := scolagrid.classes_eleve(new.id);
  return new;
end $$;
create or replace function scolagrid.portee_eleve() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  new.classes := scolagrid.classes_eleve(new.eleve_id);
  return new;
end $$;
create or replace function scolagrid.portee_contact() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  new.classes := scolagrid.classes_contact(new.id);
  return new;
end $$;
create or replace function scolagrid.portee_note() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  select e.classe_id, e.service into new.classe_id, new.service from public.evaluations e where e.id = new.evaluation_id;
  new.service := coalesce(new.service, '');
  return new;
end $$;
revoke all on function scolagrid.portee_fiche(), scolagrid.portee_eleve(), scolagrid.portee_contact(), scolagrid.portee_note() from public;

-- « zz_ » : après les contrôles existants (ordre alphabétique des déclencheurs).
create trigger zz_portee before insert or update on public.eleves for each row execute function scolagrid.portee_fiche();
create trigger zz_portee before insert or update on public.photos_eleves for each row execute function scolagrid.portee_eleve();
create trigger zz_portee before insert or update on public.historique_eleves for each row execute function scolagrid.portee_eleve();
create trigger zz_portee before insert or update on public.impressions_documents for each row execute function scolagrid.portee_eleve();
create trigger zz_portee before insert or update on public.eleves_contacts for each row execute function scolagrid.portee_eleve();
create trigger zz_portee before insert or update on public.appreciations for each row execute function scolagrid.portee_eleve();
create trigger zz_portee before insert or update on public.decisions_annee for each row execute function scolagrid.portee_eleve();
create trigger zz_portee before insert or update on public.contacts for each row execute function scolagrid.portee_contact();
create trigger zz_portee before insert or update on public.notes for each row execute function scolagrid.portee_note();
create trigger zz_portee before insert or update on public.notes_historique for each row execute function scolagrid.portee_note();

-- Quand une inscription change de classe (ou est créée, ou supprimée) : on recopie les
-- classes sur la fiche de l'élève, ce qui en dépend et ses parents. Cette recopie ne
-- passe pas par les contrôles ni la date de modification (mode « replica » le temps
-- de la recopie) : seule la colonne « classes » change.
create or replace function scolagrid.propager_classes_eleve(eleve uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare c text := scolagrid.classes_eleve(eleve); avant text := current_setting('session_replication_role');
begin
  if eleve is null or c = (select classes from public.eleves where id = eleve) then return; end if;
  perform set_config('session_replication_role', 'replica', true);
  update public.eleves set classes = c where id = eleve;
  update public.photos_eleves set classes = c where eleve_id = eleve;
  update public.historique_eleves set classes = c where eleve_id = eleve;
  update public.impressions_documents set classes = c where eleve_id = eleve;
  update public.eleves_contacts set classes = c where eleve_id = eleve;
  update public.appreciations set classes = c where eleve_id = eleve;
  update public.decisions_annee set classes = c where eleve_id = eleve;
  update public.contacts k set classes = scolagrid.classes_contact(k.id)
    where k.id in (select contact_id from public.eleves_contacts where eleve_id = eleve);
  perform set_config('session_replication_role', avant, true);
end $$;
revoke all on function scolagrid.propager_classes_eleve(uuid) from public;

create or replace function scolagrid.apres_inscription_classes() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op in ('INSERT', 'UPDATE') then perform scolagrid.propager_classes_eleve(new.eleve_id); end if;
  if tg_op = 'DELETE' or (tg_op = 'UPDATE' and old.eleve_id is distinct from new.eleve_id) then
    perform scolagrid.propager_classes_eleve(old.eleve_id);
  end if;
  return null;
end $$;
revoke all on function scolagrid.apres_inscription_classes() from public;
create trigger zz_classes after insert or delete or update of classe_id, eleve_id on public.inscriptions
  for each row execute function scolagrid.apres_inscription_classes();

-- Un parent rattaché à un élève (ou détaché) : ses classes changent.
create or replace function scolagrid.apres_lien_parent_classes() returns trigger
language plpgsql security definer set search_path = '' as $$
declare avant text := current_setting('session_replication_role');
begin
  perform set_config('session_replication_role', 'replica', true);
  update public.contacts k set classes = scolagrid.classes_contact(k.id)
    where k.id in (case when tg_op <> 'DELETE' then new.contact_id end, case when tg_op <> 'INSERT' then old.contact_id end)
      and k.classes is distinct from scolagrid.classes_contact(k.id);
  perform set_config('session_replication_role', avant, true);
  return null;
end $$;
revoke all on function scolagrid.apres_lien_parent_classes() from public;
create trigger zz_classes after insert or delete or update of contact_id, eleve_id on public.eleves_contacts
  for each row execute function scolagrid.apres_lien_parent_classes();

-- Une épreuve qui change de classe ou de matière : ses notes suivent.
create or replace function scolagrid.apres_epreuve_classes() returns trigger
language plpgsql security definer set search_path = '' as $$
declare avant text := current_setting('session_replication_role');
begin
  if new.classe_id is not distinct from old.classe_id and new.service is not distinct from old.service then return null; end if;
  perform set_config('session_replication_role', 'replica', true);
  update public.notes set classe_id = new.classe_id, service = new.service where evaluation_id = new.id;
  update public.notes_historique set classe_id = new.classe_id, service = new.service where evaluation_id = new.id;
  perform set_config('session_replication_role', avant, true);
  return null;
end $$;
revoke all on function scolagrid.apres_epreuve_classes() from public;
create trigger zz_classes after update of classe_id, matiere_id on public.evaluations
  for each row execute function scolagrid.apres_epreuve_classes();

-- Les données existantes (sans contrôles ni date de modification) ------------------------------
set local session_replication_role = replica;
update public.eleves e set classes = scolagrid.classes_eleve(e.id);
update public.photos_eleves t set classes = e.classes from public.eleves e where e.id = t.eleve_id;
update public.historique_eleves t set classes = e.classes from public.eleves e where e.id = t.eleve_id;
update public.impressions_documents t set classes = e.classes from public.eleves e where e.id = t.eleve_id;
update public.eleves_contacts t set classes = e.classes from public.eleves e where e.id = t.eleve_id;
update public.appreciations t set classes = e.classes from public.eleves e where e.id = t.eleve_id;
update public.decisions_annee t set classes = e.classes from public.eleves e where e.id = t.eleve_id;
update public.contacts k set classes = scolagrid.classes_contact(k.id);
update public.notes n set classe_id = e.classe_id, service = e.service from public.evaluations e where e.id = n.evaluation_id;
update public.notes_historique n set classe_id = e.classe_id, service = e.service from public.evaluations e where e.id = n.evaluation_id;
set local session_replication_role = origin;
