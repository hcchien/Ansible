defmodule Mix.Tasks.Elix.SeedV3 do
  @shortdoc "Idempotently seeds the 6 V3 launch topic boards and welcome threads."

  use Mix.Task

  @impl Mix.Task
  def run(_args) do
    Mix.Task.run("app.start")
    {:ok, summary} = AnsibleRelay.V3Seeder.seed!()

    Mix.shell().info(
      "Seeded #{length(summary.boards)} V3 launch boards under #{summary.seed_did}"
    )
  end
end
