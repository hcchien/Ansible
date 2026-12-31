defmodule AnsibleRelay.Repo.Migrations.DeduplicateReportsByReason do
  use Ecto.Migration

  def up do
    replace_indexes(true)
  end

  def down do
    execute("LOCK TABLE safety_events, forum_host_reports IN ACCESS EXCLUSIVE MODE")

    %{rows: [[safety]]} =
      repo().query!("""
      SELECT count(*) FROM (
        SELECT 1 FROM safety_events WHERE status = 'open'
        GROUP BY reporter_did, event_type, target_kind, target_ref
        HAVING count(*) > 1
      ) conflicts
      """)

    %{rows: [[board]]} =
      repo().query!("""
      SELECT count(*) FROM (
        SELECT 1 FROM forum_host_reports WHERE status = 'open'
        GROUP BY reporter_did, target_kind, target_ref
        HAVING count(*) > 1
      ) conflicts
      """)

    if safety > 0 or board > 0 do
      raise "Cannot restore report deduplication indexes: open reports with different reasons exist for the same reporter and target. Resolve those reports before retrying; no reports were deleted."
    end

    replace_indexes(false)
  end

  defp replace_indexes(include_reason) do
    extra = if include_reason, do: [:reason_code], else: []

    drop(index(:safety_events, [], name: :safety_events_open_dedup_index))
    drop(index(:forum_host_reports, [], name: :forum_host_reports_open_dedup_index))

    create(
      unique_index(
        :safety_events,
        [:reporter_did, :event_type, :target_kind, :target_ref] ++ extra,
        where: "status = 'open'",
        name: :safety_events_open_dedup_index
      )
    )

    create(
      unique_index(
        :forum_host_reports,
        [:reporter_did, :target_kind, :target_ref] ++ extra,
        where: "status = 'open'",
        name: :forum_host_reports_open_dedup_index
      )
    )
  end
end
