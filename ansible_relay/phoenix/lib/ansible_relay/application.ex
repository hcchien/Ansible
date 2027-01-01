defmodule AnsibleRelay.Application do
  use Application
  require Logger

  @impl true
  def start(_type, _args) do
    if Application.get_env(:ansible_relay, :maintenance_mode, false) do
      Supervisor.start_link(
        [
          {Bandit,
           plug: AnsibleRelay.Web.Maintenance,
           port: Application.get_env(:ansible_relay, :port, 8080)}
        ],
        strategy: :one_for_one,
        name: AnsibleRelay.Supervisor
      )
    else
      start_normal()
    end
  end

  # Finch's HTTP/2 pool can reject the first request before it connects.
  # Use HTTP/1 for the private Cloud Run origins, preserving HTTP/2 for APNs.
  @doc false
  def finch_pools(get_env \\ &System.get_env/1) do
    pools = %{
      "http://metadata.google.internal" => [protocols: [:http1]],
      "https://recaptchaenterprise.googleapis.com" => [protocols: [:http1]],
      :default => [protocols: [:http2]]
    }

    Enum.reduce(~w(EDITORIAL_MESH_URL CONSENSUS_STATS_URL), pools, fn key, acc ->
      case get_env.(key) do
        "https://" <> _ = origin -> Map.put(acc, origin, protocols: [:http1])
        _ -> acc
      end
    end)
  end

  defp start_normal do
    port = Application.get_env(:ansible_relay, :port, 4000)
    Logger.info("Starting Ansible Relay on port #{port}")

    children =
      cluster_children() ++
        abuse_limiter_children() ++
        [
          AnsibleRelay.Repo,
          {Task.Supervisor, name: AnsibleRelay.TasteReadSupervisor},
          AnsibleRelay.TasteReads,
          AnsibleRelay.Consensus.Clock,
          AnsibleRelay.Metrics,
          AnsibleRelay.IdentityCache,
          AnsibleRelay.DidAccountCache,
          AnsibleRelay.WebSessionStore,
          AnsibleRelay.ClientIntegrity.ChallengeStore,
          AnsibleRelay.MessengerStore,
          AnsibleRelay.AbuseDetector,
          AnsibleRelay.ForumHost.ReportRateLimiter,
          AnsibleRelay.CommunityNotes.RateLimiter,
          AnsibleRelay.OpStore,
          {Finch, name: AnsibleRelay.Finch, pools: finch_pools()},
          # Supervises the wake-push send tasks so a slow push endpoint can't
          # back up the WakeScheduler mailbox.
          {Task.Supervisor, name: AnsibleRelay.Push.WakeTaskSupervisor},
          AnsibleRelay.Push.WakeScheduler,
          # Deletes expired POST /api/v3/content Idempotency-Key records (72h TTL).
          AnsibleRelay.ContentIdempotencyCleanupWorker,
          # Drives outbound ActivityPub delivery. No-op unless
          # :activity_pub_delivery_enabled is true (default off); see the module.
          AnsibleRelay.ActivityPub.DeliveryPoller,
          {Bandit,
           [plug: AnsibleRelay.Web.Router, port: port] ++
             Application.get_env(:ansible_relay, :listen_options, [])}
        ]

    opts = [strategy: :one_for_one, name: AnsibleRelay.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Starts Erlang clustering only when a topology is configured (multi-node /
  # GKE). Single-node (Cloud Run, dev, tests) has an empty topology and runs no
  # cluster supervisor; horizontal scaling there is via shared PostgreSQL.
  defp cluster_children do
    case Application.get_env(:libcluster, :topologies, []) do
      [] ->
        []

      topologies ->
        [{Cluster.Supervisor, [topologies, [name: AnsibleRelay.ClusterSupervisor]]}]
    end
  end

  # Starts the Redis connection only when a shared abuse limiter is configured.
  defp abuse_limiter_children do
    case Application.get_env(:ansible_relay, :abuse_limiter_redis_url) do
      nil -> []
      url -> [{Redix, {url, [name: :relay_redis]}}]
    end
  end
end
