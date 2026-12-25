defmodule AnsibleRelay.Repo.Migrations.ClosedEditorialEvents do
  use Ecto.Migration

  def up do
    execute("""
    CREATE VIEW public.closed_editorial_events WITH (security_barrier=true) AS
      SELECT DISTINCT event_id FROM public.consensus_draft_reviews
      WHERE decision IN ('reject','publish')
    """)

    execute("REVOKE ALL ON public.closed_editorial_events FROM PUBLIC")

    execute("""
    DO $grant$
    BEGIN
      IF to_regrole('elix_nd_writer') IS NOT NULL THEN
        GRANT SELECT ON public.closed_editorial_events TO elix_nd_writer;
      END IF;
    END
    $grant$
    """)
  end

  def down, do: execute("DROP VIEW public.closed_editorial_events")
end
