defmodule AnsibleRelay.Repo.Migrations.PrivateAuthorSubscriptions do
  use Ecto.Migration

  def change do
    create table(:private_author_subscriptions, primary_key: false) do
      add(:account_id, references(:hosted_accounts, type: :uuid, on_delete: :delete_all),
        primary_key: true
      )

      add(:author_did, :string, primary_key: true)
    end
  end
end
