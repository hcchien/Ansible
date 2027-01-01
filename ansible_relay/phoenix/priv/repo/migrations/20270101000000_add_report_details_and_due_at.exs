defmodule AnsibleRelay.Repo.Migrations.AddReportDetailsAndDueAt do
  use Ecto.Migration

  # Private U3 report details and the 7-day review deadline.
  # due_at is backfilled as inserted_at + 7 days for existing cases.
  def up do
    for table <- [:safety_events, :forum_host_reports] do
      alter table(table) do
        add(:source_url, :text)
        add(:signals, {:array, :text}, null: false, default: [])
        add(:due_at, :utc_datetime_usec)
      end

      execute("UPDATE #{table} SET due_at = inserted_at + interval '7 days' WHERE due_at IS NULL")

      # Raw inserts (cleanup scripts, fixtures) also get a deadline.
      alter table(table) do
        modify(:due_at, :utc_datetime_usec,
          null: false,
          default: fragment("(now() AT TIME ZONE 'utc') + interval '7 days'")
        )
      end
    end

    create(
      index(:safety_events, [:due_at],
        where: "status = 'open'",
        name: :safety_events_open_due_at_index
      )
    )
  end

  def down do
    drop(index(:safety_events, [:due_at], name: :safety_events_open_due_at_index))

    for table <- [:safety_events, :forum_host_reports] do
      alter table(table) do
        remove(:due_at)
        remove(:signals)
        remove(:source_url)
      end
    end
  end
end
