defmodule AnsibleRelay.Repo.Migrations.CreateHostedBoardSubscriptions do
  use Ecto.Migration

  def change do
    create table(:hosted_board_subscriptions, primary_key: false) do
      add(:account_id, references(:hosted_accounts, type: :uuid, on_delete: :delete_all),
        primary_key: true
      )

      add(
        :board_id,
        references(:forum_host_boards,
          column: :hosted_board_id,
          type: :string,
          on_delete: :delete_all
        ), primary_key: true)
    end

    create(index(:hosted_board_subscriptions, [:board_id]))
  end
end
