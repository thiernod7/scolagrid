-- La synchronisation (powersync_role) doit pouvoir lire chaque table publique :
-- un oubli de droit bloque le déploiement des règles (voir migration 051).
\set ON_ERROR_STOP on
begin;
do $$
declare manquantes text;
begin
  select string_agg(c.relname, ', ' order by c.relname) into manquantes
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind in ('r', 'p')  -- tables ordinaires et partitionnées
    and not has_table_privilege('powersync_role', c.oid, 'select');
  assert manquantes is null, format('powersync_role ne peut pas lire : %s', manquantes);
end $$;
-- La table au cœur du blocage.
do $$ begin
  assert has_table_privilege('powersync_role', 'public.enseignements', 'select'), 'enseignements lisible par powersync_role';
end $$;
rollback;
\echo '051 lectures powersync : OK'
