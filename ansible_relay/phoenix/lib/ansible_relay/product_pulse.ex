defmodule AnsibleRelay.ProductPulse do
  @moduledoc """
  Constitutional product measurement (PM review P1; design doc
  `docs/superpowers/specs/2026-07-03-constitutional-measurement-design.md`).

  Aggregate-only activation/retention/board-activity gauges computed
  server-side from data the relay already holds for its core function (the
  op log and DID accounts) and exposed on the existing Prometheus
  `/metrics` endpoint. Constitution boundaries enforced by construction:

    * No new data collection — every series is a `COUNT(...)` over existing
      rows; nothing per-user is stored, emitted, or labeled.
    * No client-side analytics/telemetry — the app sends nothing.
    * Coarse windows (1d/7d/28d) only; no cohorts smaller than the whole
      relay population, no per-DID or per-board output.

  Sampled by the Metrics poller on a slow cadence — these are COUNT DISTINCT
  scans, priced accordingly.
  """

  import Ecto.Query

  alias AnsibleRelay.{
    Db.DidAccount,
    Db.HostedAccount,
    Db.Op,
    Db.HostedContent,
    Metrics,
    Repo
  }

  @windows [{"1d", 1}, {"7d", 7}, {"28d", 28}]

  @doc "Sample every product-pulse gauge. Safe to call directly in tests."
  def sample do
    now = DateTime.utc_now()

    Metrics.set("elix_registered_dids", %{}, count(from(d in DidAccount)))

    for {label, days} <- @windows do
      since = DateTime.add(now, -days * 86_400, :second)

      Metrics.set(
        "elix_active_authors",
        %{window: label},
        count(
          from(o in Op,
            where: o.received_at >= ^since,
            select: o.author_did,
            distinct: true
          )
        )
      )

      active_boards =
        from(o in Op,
          where:
            o.received_at >= ^since and o.entity_type in ["thread", "post"] and
              fragment("COALESCE(?::jsonb ->> 'boardId', '') <> ''", o.payload),
          select: %{board_id: fragment("(?::jsonb ->> 'boardId')", o.payload)},
          distinct: true
        )

      Metrics.set(
        "elix_active_boards",
        %{window: label},
        count(from(b in subquery(active_boards)))
      )
    end

    week_ago = DateTime.add(now, -7 * 86_400, :second)

    # Activation: authors whose FIRST op landed inside the last 7 days.
    # Retention proxy: authors active in the last 7 days whose first op is
    # older — they came back. Both are single aggregate counts.
    first_ops =
      from(o in Op,
        group_by: o.author_did,
        select: %{author_did: o.author_did, first_at: min(o.received_at)}
      )

    active_dids =
      from(o in Op,
        where: o.received_at >= ^week_ago,
        select: o.author_did,
        distinct: true
      )

    Metrics.set(
      "elix_new_authors",
      %{window: "7d"},
      count(from(f in subquery(first_ops), where: f.first_at >= ^week_ago))
    )

    Metrics.set(
      "elix_returning_authors",
      %{window: "7d"},
      count(
        from(f in subquery(first_ops),
          where: f.first_at < ^week_ago and f.author_did in subquery(active_dids)
        )
      )
    )

    sample_v3_health(week_ago)

    :ok
  end

  # V3 Phase 3 aggregate conversion & verified-human retention gauges (zero PII).
  defp sample_v3_health(week_ago) do
    lv0 = count(from(a in HostedAccount, where: a.trust_tier == 0))
    lv1 = count(from(a in HostedAccount, where: a.trust_tier == 1))
    lv2 = count(from(a in HostedAccount, where: a.trust_tier == 2))
    total = lv0 + lv1 + lv2

    Metrics.set("elix_v3_hosted_accounts", %{trust_tier: "0"}, lv0)
    Metrics.set("elix_v3_hosted_accounts", %{trust_tier: "1"}, lv1)
    Metrics.set("elix_v3_hosted_accounts", %{trust_tier: "2"}, lv2)

    lv1_ratio = if total > 0, do: Float.round((lv1 + lv2) / total, 4), else: 0.0
    lv2_ratio = if total > 0, do: Float.round(lv2 / total, 4), else: 0.0
    Metrics.set("elix_v3_lv1_conversion_ratio", %{}, lv1_ratio)
    Metrics.set("elix_v3_lv2_conversion_ratio", %{}, lv2_ratio)

    human_first_posts =
      from(f in HostedContent,
        where:
          f.deleted == false and f.trust_tier >= 1 and
            f.entity_type in ^AnsibleRelay.HostedContentStore.feed_types(),
        group_by: f.author_did,
        select: %{author_did: f.author_did, first_at: min(f.created_at)}
      )

    recent_human_authors =
      from(f in HostedContent,
        where:
          f.deleted == false and f.trust_tier >= 1 and f.created_at >= ^week_ago and
            f.entity_type in ^AnsibleRelay.HostedContentStore.feed_types(),
        select: f.author_did,
        distinct: true
      )

    Metrics.set(
      "elix_v3_verified_human_returning_authors",
      %{window: "7d"},
      count(
        from(h in subquery(human_first_posts),
          where: h.first_at < ^week_ago and h.author_did in subquery(recent_human_authors)
        )
      )
    )
  end

  defp count(query) do
    Repo.aggregate(query, :count)
  rescue
    _ -> 0
  end
end
