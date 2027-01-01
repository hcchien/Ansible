defmodule AnsibleRelay.SafetyReports do
  @moduledoc """
  Operator-visible safety reports created by explicit user report/block actions.

  These records are an intake and audit queue only. They do not delete content,
  change trust tier, or globally restrict the reported DID. Host/community
  moderation remains reason-coded and scoped to the host that takes an action.
  """

  import Ecto.Query
  require Logger

  alias AnsibleRelay.Db.SafetyEvent
  alias AnsibleRelay.ForumHost.ReportReason
  alias AnsibleRelay.Repo

  def create(attrs, opts \\ []) do
    with :ok <- ReportReason.validate(attrs[:reason_code], attrs[:note]),
         :ok <- ReportReason.validate_target(attrs[:reason_code], attrs[:target_kind]),
         :ok <- validate_distinct_users(attrs[:reporter_did], attrs[:subject_did]),
         :ok <- validate_shape(attrs) do
      case open_duplicate(attrs) do
        %SafetyEvent{} = existing ->
          {:ok, :duplicate, existing}

        nil ->
          with :ok <- check_rate(attrs, opts) do
            insert(attrs)
          end
      end
    end
  end

  defp check_rate(attrs, opts) do
    if Keyword.get(opts, :rate_limit, false),
      do: AnsibleRelay.ForumHost.ReportRateLimiter.check_reporter(attrs[:reporter_did]),
      else: :ok
  end

  defp insert(attrs) do
    changeset =
      SafetyEvent.changeset(
        %SafetyEvent{},
        attrs
        |> Map.put(:status, "open")
        |> Map.merge(AnsibleRelay.ReportDetails.new_case_fields(attrs))
      )

    case Repo.insert(changeset, log: false) do
      {:ok, event} ->
        # Cloud Logging routes this signal to the operator's notification
        # channel. The durable intake row holds details; logs contain no PII.
        Logger.warning("ELIX_SAFETY_REPORT_RECEIVED event_id=#{event.id}")
        {:ok, :created, event}

      {:error, changeset} ->
        case open_duplicate(attrs) do
          %SafetyEvent{} = existing -> {:ok, :duplicate, existing}
          nil -> {:error, changeset}
        end
    end
  end

  def list_open do
    SafetyEvent
    |> where(status: "open")
    |> order_by(desc: :id)
    |> Repo.all()
  end

  defp validate_distinct_users(reporter, subject)
       when is_binary(reporter) and is_binary(subject) and reporter == subject,
       do: {:error, :cannot_report_self}

  defp validate_distinct_users(_reporter, _subject), do: :ok

  defp validate_shape(attrs) do
    if attrs[:event_type] in SafetyEvent.event_types() and
         attrs[:target_kind] in SafetyEvent.target_kinds() and
         present?(attrs[:reporter_did]) and present?(attrs[:target_ref]) and
         (attrs[:event_type] != "block_user" or present?(attrs[:subject_did])) do
      :ok
    else
      {:error, :invalid_safety_event}
    end
  end

  defp open_duplicate(attrs) do
    Repo.one(
      from(e in SafetyEvent,
        where:
          e.reporter_did == ^attrs[:reporter_did] and
            e.event_type == ^attrs[:event_type] and
            e.target_kind == ^attrs[:target_kind] and
            e.target_ref == ^attrs[:target_ref] and e.reason_code == ^attrs[:reason_code] and
            e.status == "open",
        limit: 1
      )
    )
  end

  defp present?(value), do: is_binary(value) and String.trim(value) != ""
end
