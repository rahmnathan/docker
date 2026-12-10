-- Read-only login for the PUBLIC (anonymous) Grafana "LocalMovies streams" dashboard.
-- Anyone who can open Grafana can send arbitrary SQL through this datasource, so this role may only
-- read the anonymized view localmovies.public.media_view_locations (granted by the LocalMovies
-- repeatable migration R__MEDIA_VIEW_LOCATIONS_VIEW.sql, which runs on every app deploy that changes it).
--
-- Apply (password from the Grafana secret, never stored in git):
--   PW=$(kubectl get secret -n monitoring grafana-postgres-public -o jsonpath='{.data.password}' | base64 -d)
--   kubectl exec -i -n postgres-18 postgres-1 -c postgres -- psql -v ON_ERROR_STOP=1 -v pw="$PW" -d localmovies < grafana-public-role.sql
-- Re-running is safe.

SELECT format('CREATE ROLE grafana_public LOGIN PASSWORD %L', :'pw')
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'grafana_public') \gexec
ALTER ROLE grafana_public WITH LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOREPLICATION NOBYPASSRLS
    CONNECTION LIMIT 5 PASSWORD :'pw';
-- Keep anonymous queries cheap and harmless
ALTER ROLE grafana_public SET statement_timeout = '5s';
ALTER ROLE grafana_public SET idle_in_transaction_session_timeout = '30s';
ALTER ROLE grafana_public SET default_transaction_read_only = on;
ALTER ROLE grafana_public SET work_mem = '4MB';

GRANT CONNECT ON DATABASE localmovies TO grafana_public;
GRANT USAGE ON SCHEMA public TO grafana_public;
-- The view may not exist yet on a fresh install; the app migration grants it then.
DO $$
BEGIN
    IF to_regclass('public.media_view_locations') IS NOT NULL THEN
        GRANT SELECT ON public.media_view_locations TO grafana_public;
    END IF;
END $$;
