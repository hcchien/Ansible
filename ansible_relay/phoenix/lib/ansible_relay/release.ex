defmodule AnsibleRelay.Release do
  @moduledoc """
  Database migration tasks for the compiled OTP release.

  The production image is built with `mix release`, so `mix ecto.migrate` is not
  available at runtime. Run migrations against a deployed release with:

      bin/ansible_relay eval "AnsibleRelay.Release.migrate()"

  And roll a single repo back to a specific version with:

      bin/ansible_relay eval "AnsibleRelay.Release.rollback(AnsibleRelay.Repo, 20260101000001)"

  `with_repo/2` starts the repo (and only the repo) for the duration of the
  task, so these can run as a one-off Cloud Run Job or pre-start step without
  booting the full application supervision tree.
  """

  @app :ansible_relay

  def migrate do
    load_app()

    for repo <- repos() do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))
    end
  end

  def rollback(repo, version) do
    load_app()
    {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :down, to: version))
  end

  @doc """
  Idempotently seeds the V3 cold-start topic boards and welcome threads from a
  compiled OTP release (`bin/ansible_relay eval "AnsibleRelay.Release.seed_v3()"`).
  """
  def seed_v3 do
    load_app()
    {:ok, _} = Application.ensure_all_started(:ansible_relay)
    summary = AnsibleRelay.V3Seeder.seed!()
    IO.puts("V3 seed complete: #{inspect(summary)}")
    :ok
  end

  @doc "Dry-run or apply explicit legacy public content adoption; apply requires its dry-run fingerprint."
  def migrate_legacy_content(opts \\ []) do
    load_app()
    {:ok, _} = Application.ensure_all_started(:ansible_relay)

    case AnsibleRelay.LegacyContentMigration.run(opts) do
      {:ok, summary} -> IO.puts("ELIX_LEGACY_MIGRATION " <> Jason.encode!(summary))
      {:error, reason} -> raise "Legacy content migration stopped: #{inspect(reason)}"
    end
  end

  def link_legacy_account(opts) do
    load_app()
    {:ok, _} = Application.ensure_all_started(:ansible_relay)

    case AnsibleRelay.LegacyContentMigration.link_account(opts) do
      {:ok, summary} -> IO.puts("ELIX_LEGACY_ACCOUNT_LINK " <> Jason.encode!(summary))
      {:error, reason} -> raise "Legacy account link stopped: #{inspect(reason)}"
    end
  end

  @doc "One-time public content/social mapping; v2_handle, v3_id and consent_ref are required."
  def map_legacy_account_data(opts) do
    load_app()
    {:ok, _} = Application.ensure_all_started(:ansible_relay)

    case AnsibleRelay.LegacyAccountDataMigration.run(opts) do
      {:ok, summary} -> IO.puts("ELIX_LEGACY_ACCOUNT_DATA " <> Jason.encode!(summary))
      {:error, reason} -> raise "Legacy account data mapping stopped: #{inspect(reason)}"
    end
  end

  defp repos do
    Application.fetch_env!(@app, :ecto_repos)
  end

  defp load_app do
    Application.load(@app)
  end
end
