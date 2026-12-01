-- La table enseignements (044) donnait le droit de lecture à « authenticated »
-- mais pas à « powersync_role ». Créée après la migration 001, elle échappait aussi
-- au grant global et aux privilèges par défaut. Résultat : la synchronisation ne
-- pouvait pas lire enseignements (« permission denied »), et le déploiement des
-- nouvelles règles (périmètre par cycle) restait bloqué — les anciennes règles,
-- sans limite par cycle, continuaient de servir.
grant select on public.enseignements to powersync_role;

-- Ceinture et bretelles : on réaffirme la lecture sur toutes les tables publiques
-- (intention de la 001) pour qu'aucune table créée depuis n'ait été oubliée, et on
-- garantit les prochaines par les privilèges par défaut.
grant select on all tables in schema public to powersync_role;
alter default privileges for role postgres in schema public grant select on tables to powersync_role;
alter default privileges for role supabase_admin in schema public grant select on tables to powersync_role;
