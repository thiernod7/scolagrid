-- Test de la migration 052 : chaque ligne porte ses classes, tenues à jour par le serveur.
\set ON_ERROR_STOP on
\set a '11111111-1111-1111-1111-111111111111'
begin;
select id as org from public.organisations where cree_par = :'a' order by created_at limit 1 \gset
select i.id as insc, i.eleve_id as eleve, i.classe_id as classe_a, c.niveau_id as niveau, c.site_id as site, c.annee_id as annee, n.cycle
  from public.inscriptions i join public.classes c on c.id = i.classe_id join public.niveaux n on n.id = c.niveau_id
  where i.organisation_id = :'org'
    and (select count(*) from public.inscriptions j where j.eleve_id = i.eleve_id) = 1
  order by (select count(*) from public.eleves_contacts ec where ec.eleve_id = i.eleve_id) desc limit 1 \gset
select set_config('test.eleve', :'eleve', false), set_config('test.classe_a', :'classe_a', false);

-- Les données existantes ont été remplies.
do $$ begin
  assert not exists (select 1 from public.eleves e where e.classes <> scolagrid.classes_eleve(e.id)), 'Classes des élèves remplies';
  assert not exists (select 1 from public.eleves_contacts t join public.eleves e on e.id = t.eleve_id where t.classes <> e.classes),
    'Classes des liens parents remplies';
  assert not exists (select 1 from public.contacts k where k.classes <> scolagrid.classes_contact(k.id)), 'Classes des parents remplies';
  assert (select classes from public.eleves where id = current_setting('test.eleve')::uuid)
         = format('["%s"]', current_setting('test.classe_a')), 'Format : liste JSON des classes';
end $$;

-- Une note reçoit la classe et le service de son épreuve.
select m.id as matiere from public.matieres m where m.niveau_id = :'niveau' limit 1 \gset
insert into public.periodes_evaluation (organisation_id, annee_id, cycle, ordre, libelle, debut, fin)
  values (:'org', :'annee', :'cycle', 6, 'Période test 052', '2026-01-01', '2026-12-31') on conflict do nothing;
select id as periode from public.periodes_evaluation where annee_id = :'annee' and cycle = :'cycle' and ordre = 6 \gset
insert into public.types_evaluation (organisation_id, libelle) values (:'org', 'Test 052') returning id as type \gset
insert into public.evaluations (organisation_id, periode_id, classe_id, matiere_id, type_id, date_evaluation)
  values (:'org', :'periode', :'classe_a', :'matiere', :'type', '2026-03-02') returning id as ev \gset
insert into public.notes (organisation_id, evaluation_id, eleve_id, valeur, etat) values (:'org', :'ev', :'eleve', 12, 'note');
select set_config('test.ev', :'ev', false), set_config('test.service', :'classe_a' || '|' || :'matiere', false);
do $$ declare n public.notes; begin
  select * into n from public.notes where evaluation_id = current_setting('test.ev')::uuid;
  assert n.classe_id = current_setting('test.classe_a')::uuid, 'Note : classe de l''épreuve';
  assert n.service = current_setting('test.service'), format('Note : service de l''épreuve (%s)', n.service);
end $$;

-- L'élève change de classe : sa fiche, ses liens parents et ses parents suivent,
-- sans toucher à la date de modification.
insert into public.classes (organisation_id, site_id, annee_id, niveau_id, nom)
  values (:'org', :'site', :'annee', :'niveau', 'Test 052 B') returning id as classe_b \gset
select set_config('test.classe_b', :'classe_b', false),
       set_config('test.maj', (select updated_at::text from public.eleves where id = :'eleve'), false);
update public.inscriptions set classe_id = :'classe_b' where id = :'insc';
do $$ declare e public.eleves; begin
  select * into e from public.eleves where id = current_setting('test.eleve')::uuid;
  assert e.classes = format('["%s"]', current_setting('test.classe_b')), format('Fiche : nouvelle classe (%s)', e.classes);
  assert e.updated_at::text = current_setting('test.maj'), 'Date de modification de la fiche inchangée';
  assert not exists (select 1 from public.eleves_contacts where eleve_id = e.id and classes <> e.classes), 'Liens parents suivent';
  assert not exists (select 1 from public.contacts k join public.eleves_contacts ec on ec.contact_id = k.id
                     where ec.eleve_id = e.id and k.classes not like '%' || current_setting('test.classe_b') || '%'),
    'Parents : nouvelle classe';
  assert not exists (select 1 from public.historique_eleves where eleve_id = e.id and classes <> e.classes), 'Historique suit';
end $$;

-- Une écriture de l'app ne peut pas fausser les classes.
update public.eleves set classes = '["autre"]' where id = :'eleve';
do $$ begin
  assert (select classes from public.eleves where id = current_setting('test.eleve')::uuid)
         = format('["%s"]', current_setting('test.classe_b')), 'Classes recalculées par le serveur';
  assert current_setting('session_replication_role') = 'origin', 'Contrôles de nouveau actifs';
end $$;
rollback;
\echo '052 synchronisation par classe : OK'
