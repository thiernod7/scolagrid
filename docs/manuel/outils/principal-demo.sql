-- Un PRINCIPAL fictif pour l'école de démonstration (ESSAI seulement), limité au
-- collège et au lycée : sert à capturer la vue d'un « responsable de cycle ».
-- Son compte utilise le numéro de test 224620000002 (code fixe 123456 sur l'essai).
-- Rejouable. Variable psql : tel (numéro de l'école de démonstration).
\set ON_ERROR_STOP on
\set ptel 224620000002
begin;
select o.id as org
  from auth.users u join public.organisations o on o.cree_par = u.id and o.nom = 'Groupe scolaire Les Manguiers'
  where u.phone = :'tel' limit 1 \gset
-- Le compte du principal (créé s'il n'existe pas). GoTrue exige des chaînes vides
-- (et non NULL) sur ses colonnes de jetons, sinon l'envoi du code échoue.
insert into auth.users (id, instance_id, aud, role, phone, phone_confirmed_at, created_at, updated_at,
                        raw_app_meta_data, raw_user_meta_data, is_sso_user, is_anonymous,
                        confirmation_token, recovery_token, email_change, email_change_token_new,
                        email_change_token_current, phone_change, phone_change_token, reauthentication_token)
select gen_random_uuid(), '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', :'ptel', now(), now(), now(),
       '{"provider":"phone","providers":["phone"]}'::jsonb, '{}'::jsonb, false, false,
       '', '', '', '', '', '', '', ''
where not exists (select 1 from auth.users where phone = :'ptel');
-- Répare une ligne héritée d'un essai précédent (jetons NULL → chaîne vide).
update auth.users set
  confirmation_token = coalesce(confirmation_token, ''), recovery_token = coalesce(recovery_token, ''),
  email_change = coalesce(email_change, ''), email_change_token_new = coalesce(email_change_token_new, ''),
  email_change_token_current = coalesce(email_change_token_current, ''), phone_change = coalesce(phone_change, ''),
  phone_change_token = coalesce(phone_change_token, ''), reauthentication_token = coalesce(reauthentication_token, ''),
  phone_confirmed_at = coalesce(phone_confirmed_at, now())
where phone = :'ptel';
select id as pu from auth.users where phone = :'ptel' \gset
-- Sa fiche, reliée à son compte, responsable du collège et du lycée.
select count(*) > 0 as deja from public.personnel where organisation_id = :'org' and nom_complet = 'Mamadou BARRY' \gset
\if :deja
  update public.personnel set user_id = :'pu' where organisation_id = :'org' and nom_complet = 'Mamadou BARRY';
  update public.affectations a set cycles = array['college','lycee']
    from public.personnel p where p.id = a.personnel_id and p.organisation_id = :'org' and p.nom_complet = 'Mamadou BARRY';
\else
  insert into public.personnel (organisation_id, nom_complet, telephone, user_id)
    values (:'org', 'Mamadou BARRY', :'ptel', :'pu') returning id as fiche \gset
  insert into public.affectations (organisation_id, personnel_id, fonction, libelle, cycles)
    values (:'org', :'fiche', 'responsable_cycle', 'Principal', array['college','lycee']);
\endif
select scolagrid.recalculer_acces(id) from public.personnel where organisation_id = :'org' and nom_complet = 'Mamadou BARRY';
commit;
\echo 'Principal de démonstration prêt (collège et lycée).'
