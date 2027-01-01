-- B6: temporary read-only role for the two B6 verification queries.
-- HC must run this manually with psql against production:
--   psql ... -v ON_ERROR_STOP=1 -v ro_password="$RO_PASSWORD" -f scripts/migrations/b6_readonly_role.sql
-- Run as the owner of ansible_relay_prod, schema public and the tables below,
-- with CREATEROLE; or as a member of cloudsqlsuperuser (recommended: postgres).
-- This is not an Ecto migration and never runs during deployment.
-- Never replace the psql variable below with a real password in this file.

\set ON_ERROR_STOP on
\if :{?ro_password}
\else
DO $$ BEGIN
  RAISE EXCEPTION 'Missing psql variable ro_password';
END $$;
\endif

BEGIN;
SET LOCAL search_path = pg_catalog, public;
SET LOCAL lock_timeout = '5s';

DO $$
BEGIN
  IF current_database() <> 'ansible_relay_prod' THEN
    RAISE EXCEPTION 'Unexpected database: expected ansible_relay_prod';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_roles
    WHERE rolname = current_user AND (rolsuper OR rolcreaterole)
  ) THEN
    RAISE EXCEPTION 'Current user lacks CREATEROLE; use the DB owner or a cloudsqlsuperuser member';
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_catalog.pg_class c
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relname IN ('forum_host_boards', 'hosted_contents',
                        'forum_host_accepted_intents', 'hosted_accounts')
      AND c.relrowsecurity
  ) THEN
    RAISE EXCEPTION 'Row-level security is enabled; review it before creating the read-only role';
  END IF;
END $$;

SELECT length(:'ro_password') >= 24
       AND :'ro_password' ~ '^[A-Za-z0-9]+$'
       AS ro_password_ok \gset
\if :ro_password_ok
\else
DO $$ BEGIN
  RAISE EXCEPTION 'ro_password must be at least 24 alphanumeric characters; generate a new random password';
END $$;
\endif

CREATE ROLE elix_readonly_b6 WITH LOGIN NOINHERIT CONNECTION LIMIT 2
  PASSWORD :'ro_password';

ALTER ROLE elix_readonly_b6 SET default_transaction_read_only = on;
ALTER ROLE elix_readonly_b6 SET statement_timeout = '30s';
ALTER ROLE elix_readonly_b6 SET lock_timeout = '5s';
ALTER ROLE elix_readonly_b6 SET idle_in_transaction_session_timeout = '30s';
ALTER ROLE elix_readonly_b6 SET search_path = public;

GRANT CONNECT ON DATABASE ansible_relay_prod TO elix_readonly_b6;
GRANT USAGE ON SCHEMA public TO elix_readonly_b6;

-- Only the columns used by the two current B6 verification queries.
-- In particular, hosted_accounts key and credential columns are not granted.
GRANT SELECT (hosted_board_id, slug, description, access_policy, content_visibility)
  ON public.forum_host_boards TO elix_readonly_b6;
GRANT SELECT (publication_id, entity_type, entity_id, author_did, board_id,
              payload, visibility, deleted, sig_verified)
  ON public.hosted_contents TO elix_readonly_b6;
GRANT SELECT (intent_id, author_did, action, result_kind, result_id)
  ON public.forum_host_accepted_intents TO elix_readonly_b6;
GRANT SELECT (did, handle, auth_method)
  ON public.hosted_accounts TO elix_readonly_b6;

REVOKE CREATE ON SCHEMA public FROM elix_readonly_b6;
-- No default privileges and no membership in any other role.

-- GRANT can warn without failing when the executor lacks privileges.
-- Also abort if PUBLIC grants give this role access beyond the intended scope.
DO $$
DECLARE
  expected jsonb := '{
    "forum_host_boards": ["hosted_board_id","slug","description","access_policy","content_visibility"],
    "hosted_contents": ["publication_id","entity_type","entity_id","author_did","board_id","payload","visibility","deleted","sig_verified"],
    "forum_host_accepted_intents": ["intent_id","author_did","action","result_kind","result_id"],
    "hosted_accounts": ["did","handle","auth_method"]
  }';
  r record;
BEGIN
  IF NOT has_database_privilege('elix_readonly_b6', current_database(), 'CONNECT')
     OR has_database_privilege('elix_readonly_b6', current_database(), 'CREATE')
     OR NOT has_schema_privilege('elix_readonly_b6', 'public', 'USAGE')
     OR has_schema_privilege('elix_readonly_b6', 'public', 'CREATE') THEN
    RAISE EXCEPTION 'Unexpected database or public schema privileges';
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_catalog.pg_auth_members m
    JOIN pg_catalog.pg_roles u ON u.oid = m.member
    WHERE u.rolname = 'elix_readonly_b6'
  ) THEN
    RAISE EXCEPTION 'Read-only role unexpectedly belongs to another role';
  END IF;

  FOR r IN
    SELECT n.nspname, c.oid, c.relname, c.relkind
    FROM pg_catalog.pg_class c
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname <> 'information_schema'
      AND n.nspname !~ '^pg_'
      AND c.relkind IN ('r','p','v','m','f')
  LOOP
    IF has_table_privilege('elix_readonly_b6', r.oid,
         'INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
       OR has_any_column_privilege('elix_readonly_b6', r.oid,
         'INSERT,UPDATE,REFERENCES') THEN
      RAISE EXCEPTION 'Read-only role would have write privileges on %.%', r.nspname, r.relname;
    END IF;

    IF EXISTS (
      SELECT 1 FROM pg_catalog.pg_attribute a
      WHERE a.attrelid = r.oid AND a.attnum > 0 AND NOT a.attisdropped
        AND has_column_privilege('elix_readonly_b6', r.oid, a.attnum, 'SELECT')
      AND NOT (
        r.nspname = 'public'
        AND coalesce(expected -> r.relname, '[]'::jsonb) ? a.attname::text
      )
    ) THEN
      RAISE EXCEPTION 'Read-only role would have extra SELECT privileges on %.%', r.nspname, r.relname;
    END IF;
  END LOOP;

  FOR r IN
    SELECT e.key AS table_name, col.value AS column_name
    FROM jsonb_each(expected) e
    CROSS JOIN LATERAL jsonb_array_elements_text(e.value) col
  LOOP
    IF NOT has_column_privilege('elix_readonly_b6',
         format('public.%I', r.table_name), r.column_name, 'SELECT') THEN
      RAISE EXCEPTION 'Missing SELECT privilege on public.%.%', r.table_name, r.column_name;
    END IF;
  END LOOP;

  IF EXISTS (
    SELECT 1 FROM pg_catalog.pg_namespace n
    WHERE n.nspname <> 'information_schema' AND n.nspname !~ '^pg_'
      AND has_schema_privilege('elix_readonly_b6', n.oid, 'CREATE')
  ) THEN
    RAISE EXCEPTION 'Read-only role would have CREATE privilege on a schema';
  END IF;
END $$;

COMMIT;
\unset ro_password
