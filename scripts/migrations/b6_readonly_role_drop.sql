-- B6 teardown: remove the temporary read-only role.
-- HC must run this manually with psql against production, using the same
-- DB owner / cloudsqlsuperuser member that created the role.
-- Close all elix_readonly_b6 sessions first.

\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SET LOCAL lock_timeout = '5s';

DO $$
BEGIN
  IF current_database() <> 'ansible_relay_prod' THEN
    RAISE EXCEPTION 'Unexpected database: expected ansible_relay_prod';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_catalog.pg_stat_activity
             WHERE usename = 'elix_readonly_b6') THEN
    RAISE EXCEPTION 'Close all elix_readonly_b6 sessions before dropping the role';
  END IF;
END $$;

SELECT EXISTS (SELECT 1 FROM pg_catalog.pg_roles
               WHERE rolname = 'elix_readonly_b6') AS role_exists \gset
\if :role_exists
REVOKE SELECT (hosted_board_id, slug, description, access_policy, content_visibility)
  ON public.forum_host_boards FROM elix_readonly_b6;
REVOKE SELECT (publication_id, entity_type, entity_id, author_did, board_id,
               payload, visibility, deleted, sig_verified)
  ON public.hosted_contents FROM elix_readonly_b6;
REVOKE SELECT (intent_id, author_did, action, result_kind, result_id)
  ON public.forum_host_accepted_intents FROM elix_readonly_b6;
REVOKE SELECT (did, handle, auth_method)
  ON public.hosted_accounts FROM elix_readonly_b6;

REVOKE CREATE, USAGE ON SCHEMA public FROM elix_readonly_b6;
REVOKE CONNECT ON DATABASE ansible_relay_prod FROM elix_readonly_b6;
DROP ROLE elix_readonly_b6;
\else
\echo 'elix_readonly_b6 does not exist; nothing to drop.'
\endif

COMMIT;
