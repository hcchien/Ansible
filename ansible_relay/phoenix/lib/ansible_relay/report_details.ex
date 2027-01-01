defmodule AnsibleRelay.ReportDetails do
  @moduledoc """
  Optional private report details (U3): source_url and signals.

  Both are stored on the case and shown only to the reviewers of that case.
  source_url is validated syntactically and never fetched by the server.
  """

  @misinfo ~w(inaccurate outdated misleading unsourced)
  @automated ~w(high_frequency repeated_content irrelevant_replies
                similar_across_accounts external_link_flood appears_automated)
  @signals %{
    "suspected_misinformation" => @misinfo,
    "suspected_automated_or_ai_account" => @automated
  }
  @source_url_reasons ~w(suspected_misinformation)
  @max_source_url 2048
  @default_due_days 7

  def signals_for(reason), do: Map.get(@signals, reason, [])
  def max_source_url_length, do: @max_source_url

  @doc """
  Validates optional source_url and signals from a request map.
  Absent or null fields are accepted so older clients are unaffected.
  """
  def parse(params, reason) when is_map(params) do
    with {:ok, url} <- parse_source_url(Map.get(params, "source_url"), reason),
         {:ok, signals} <- parse_signals(Map.get(params, "signals"), reason) do
      {:ok, %{source_url: url, signals: signals}}
    end
  end

  def parse(_params, _reason), do: {:error, :invalid_safety_event}

  defp parse_source_url(nil, _reason), do: {:ok, nil}

  defp parse_source_url(value, reason) when is_binary(value) do
    url = String.trim(value)

    cond do
      url == "" -> {:ok, nil}
      reason not in @source_url_reasons -> {:error, :invalid_source_url}
      String.length(url) > @max_source_url -> {:error, :invalid_source_url}
      valid_http_url?(url) -> {:ok, url}
      true -> {:error, :invalid_source_url}
    end
  end

  defp parse_source_url(_value, _reason), do: {:error, :invalid_source_url}

  defp valid_http_url?(url) do
    cond do
      not Regex.match?(~r/^https?:\/\/[^\/?#\s\\]/i, url) ->
        false

      Regex.match?(~r/[\s\\\x00-\x1f\x7f]/, url) ->
        false

      true ->
        case URI.new(url) do
          {:ok, %URI{scheme: scheme, host: host}} when scheme in ["http", "https"] ->
            is_binary(host) and host != ""

          _ ->
            false
        end
    end
  end

  defp parse_signals(nil, _reason), do: {:ok, []}

  defp parse_signals(values, reason) when is_list(values) do
    allowed = signals_for(reason)

    if length(values) <= length(allowed) and
         Enum.all?(values, &(is_binary(&1) and &1 in allowed)) do
      {:ok, Enum.filter(allowed, &(&1 in values))}
    else
      {:error, :invalid_signals}
    end
  end

  defp parse_signals(_values, _reason), do: {:error, :invalid_signals}

  @doc "Review deadline in days after case creation (configurable, default 7)."
  def due_days do
    case Application.get_env(:ansible_relay, :report_case_due_days, @default_due_days) do
      days when is_integer(days) and days > 0 -> days
      _ -> @default_due_days
    end
  end

  def due_at(%DateTime{} = created_at),
    do:
      created_at |> DateTime.add(due_days() * 86_400, :second) |> DateTime.truncate(:microsecond)

  @doc "Private detail and deadline fields set when a case is created."
  def new_case_fields(attrs, now \\ DateTime.utc_now()) do
    %{
      source_url: attrs[:source_url],
      signals: attrs[:signals] || [],
      due_at: due_at(now)
    }
  end

  @doc "SQL equivalent of overdue?/2, shared by platform cases and board reports."
  def overdue_query(schema, now) do
    require Ecto.Query
    Ecto.Query.from(c in schema, where: c.status == "open" and c.due_at < ^now)
  end

  def overdue?(record, now \\ DateTime.utc_now())

  def overdue?(%{status: "open", due_at: %DateTime{} = due_at}, now),
    do: DateTime.compare(due_at, now) == :lt

  def overdue?(_case, _now), do: false
end
