-- Apply once as the non-login elix_nd_owner on the production Relay.
BEGIN;
DO $$ BEGIN
  IF current_database() <> 'ansible_relay_prod' OR current_user <> 'elix_nd_owner' THEN
    RAISE EXCEPTION 'unexpected migration target';
  END IF;
END $$;
CREATE SCHEMA editorial;
REVOKE ALL ON SCHEMA editorial FROM PUBLIC;

CREATE TABLE editorial.drafts (
  event_id uuid PRIMARY KEY,
  revision bigint NOT NULL CHECK (revision > 0),
  fingerprint text NOT NULL,
  batch_execution text NOT NULL,
  state text NOT NULL CHECK (state IN ('needs_review','invalid')),
  body jsonb,
  expires_at timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK ((state='invalid' AND body IS NULL) OR
         (state='needs_review' AND body IS NOT NULL AND
          body @> '{"state":"needs_review","ai_assisted":true}' AND
          body->>'event' IS NOT DISTINCT FROM event_id::text AND
          (body->>'revision')::bigint IS NOT DISTINCT FROM revision))
);
CREATE UNIQUE INDEX draft_content ON editorial.drafts(fingerprint) WHERE state='needs_review';
CREATE UNIQUE INDEX draft_title ON editorial.drafts((body->>'title')) WHERE state='needs_review';
CREATE TABLE editorial.attempts (
  event_id uuid NOT NULL, revision bigint NOT NULL, batch_execution text NOT NULL,
  started_at timestamptz NOT NULL DEFAULT now(), result text NOT NULL DEFAULT 'running',
  PRIMARY KEY(event_id,revision,batch_execution)
);
CREATE INDEX attempt_time ON editorial.attempts(started_at);
CREATE TABLE editorial.sync (
  singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
  cursor_token text NOT NULL DEFAULT ''
);
INSERT INTO editorial.sync DEFAULT VALUES;
GRANT USAGE ON SCHEMA editorial TO elix_nd_writer;
GRANT SELECT,INSERT,UPDATE ON editorial.drafts TO elix_nd_writer;
GRANT SELECT,INSERT,UPDATE(result) ON editorial.attempts TO elix_nd_writer;
GRANT SELECT,UPDATE(cursor_token) ON editorial.sync TO elix_nd_writer;
COMMIT;
