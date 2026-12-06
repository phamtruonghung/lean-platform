-- CT100 read-only probe (issue #693). Run as the OS user postgres against leanplatform.
SET default_transaction_read_only = on;
\pset format csv
\pset footer off
\echo '## identity'
SELECT current_database() AS db, current_user AS usr, now() AS measured_at,
       version() AS version, current_setting('server_version_num') AS server_version_num;
\echo '## platform schema (tables per schema, excluding system schemas)'
SELECT n.nspname AS schema, count(*) AS tables
FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE c.relkind IN ('r','p') AND n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_toast%'
GROUP BY 1 ORDER BY 1;
SELECT to_regclass('public.pgmigrations') IS NOT NULL AS has_pgmigrations,
       (SELECT count(*) FROM public.pgmigrations) AS migrations_applied,
       (SELECT max(name) FROM public.pgmigrations) AS newest_migration;
\echo '## pg_cron available vs installed'
SELECT name, default_version, installed_version FROM pg_available_extensions WHERE name = 'pg_cron';
SELECT extname, extversion FROM pg_extension WHERE extname = 'pg_cron';
SELECT current_setting('shared_preload_libraries') AS shared_preload_libraries,
       current_setting('cron.database_name', true) AS cron_database_name;
SELECT to_regclass('cron.job') IS NOT NULL AS has_cron_job \gset
\if :has_cron_job
  SELECT jobname, schedule, command, active FROM cron.job ORDER BY jobid;
\else
  \echo 'cron.job does not exist in this database'
\endif
\echo '## sqdcp_maintenance exists'
SELECT p.oid::regprocedure AS fn FROM pg_proc p WHERE p.proname = 'sqdcp_maintenance';
\echo '## partitions: newest bound per partitioned parent'
SELECT p.relname AS parent, count(*) AS partitions,
       max(c.relname) FILTER (WHERE c.relname !~ '_default$') AS newest_partition,
       (SELECT pg_get_expr(c2.relpartbound, c2.oid) FROM pg_inherits i2 JOIN pg_class c2 ON c2.oid = i2.inhrelid
         WHERE i2.inhparent = p.oid AND c2.relname !~ '_default$' ORDER BY c2.relname DESC LIMIT 1) AS newest_bound
FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid JOIN pg_class p ON p.oid = i.inhparent
WHERE p.relkind = 'p' GROUP BY p.oid, p.relname ORDER BY 1;
\echo '## rows in DEFAULT partitions (rows that missed a monthly partition)'
SELECT 'measurements_default' AS part, count(*) FROM measurements_default
UNION ALL SELECT 'audit_log_default', count(*) FROM audit_log_default;
\echo '## mv_daily_oee freshness'
SELECT schemaname, matviewname, ispopulated FROM pg_matviews WHERE matviewname = 'mv_daily_oee';
SELECT coalesce((SELECT ispopulated FROM pg_matviews WHERE matviewname = 'mv_daily_oee'), false) AS mv_ok \gset
\if :mv_ok
  SELECT max(production_date) AS newest_production_date, count(*) AS rows FROM mv_daily_oee;
\endif
