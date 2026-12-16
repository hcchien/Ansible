# Exercise the deployed context inside a transaction that is always rolled back.
# No account, session or publication is created; no preference is persisted.
Application.load(:ansible_relay)
{:ok, result, _} = Ecto.Migrator.with_repo(AnsibleRelay.Repo, fn repo ->
  [["ansible_relay_prod"]] = repo.query!("SELECT current_database()", []).rows
  [[raw_id]] = repo.query!("SELECT id FROM hosted_accounts ORDER BY inserted_at LIMIT 1", []).rows
  account_id = Ecto.UUID.load!(raw_id)
  [[board_id]] = repo.query!("SELECT hosted_board_id FROM forum_host_boards WHERE content_visibility='public' AND access_policy->>'discovery'='public' AND access_policy->'read'->>'requirement'='public' ORDER BY hosted_board_id LIMIT 1", []).rows
  before = AnsibleRelay.BoardSubscriptions.list(account_id)
  {:error, :verified_rollback} = repo.transaction(fn ->
    {:ok, %{board_id: ^board_id, subscribed: true}} = AnsibleRelay.BoardSubscriptions.set(account_id, board_id, true)
    {:ok, _} = AnsibleRelay.BoardSubscriptions.set(account_id, board_id, true)
    unless board_id in AnsibleRelay.BoardSubscriptions.list(account_id), do: raise("Subscription missing")
    [[1]] = repo.query!("SELECT count(*) FROM hosted_board_subscriptions WHERE account_id=$1 AND board_id=$2", [raw_id, board_id]).rows
    {:ok, %{subscribed: false}} = AnsibleRelay.BoardSubscriptions.set(account_id, board_id, false)
    if board_id in AnsibleRelay.BoardSubscriptions.list(account_id), do: raise("Unsubscribe failed")
    repo.rollback(:verified_rollback)
  end)
  unless before == AnsibleRelay.BoardSubscriptions.list(account_id), do: raise("Preferences changed during verification")
  %{subscribe: true, idempotent: true, unsubscribe: true, preferences_unchanged: true}
end)
IO.puts("ELIX_SUBSCRIPTIONS_VERIFIED " <> Jason.encode!(result))
