defmodule AnsibleRelay.B1dOverdueCheckTest do
  use ExUnit.Case, async: false
  import Ecto.Query
  import ExUnit.CaptureLog

  alias AnsibleRelay.{Repo, SafetyQueue, SafetyOverdueCheck}
  alias AnsibleRelay.Db.{SafetyEvent, ForumHostReport}

  @now ~U[2027-01-10 00:00:00.000000Z]
  @key {SafetyQueue, :overdue_logged_at}
  @admin "did:web:b1d-admin-private"

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    old_config = Application.get_env(:ansible_relay, :safety_overdue_check)
    old_admin = System.get_env("ELIX_SAFETY_ADMIN_DIDS")
    :persistent_term.erase(@key)
    clock = :ets.new(:b1d_clock, [:public, :set])
    :ets.insert(clock, {:now, @now})

    on_exit(fn ->
      Application.put_env(:ansible_relay, :safety_overdue_check, old_config)
      :persistent_term.erase(@key)

      if old_admin,
        do: System.put_env("ELIX_SAFETY_ADMIN_DIDS", old_admin),
        else: System.delete_env("ELIX_SAFETY_ADMIN_DIDS")
    end)

    %{clock: clock}
  end

  defp start_check(ctx, opts \\ []) do
    parent = self()
    clock = ctx.clock

    base = [
      name: nil,
      enabled: true,
      clock: fn -> :ets.lookup_element(clock, :now, 2) end,
      timer: fn pid, msg, delay ->
        send(parent, {:timer, pid, msg, delay})
        make_ref()
      end
    ]

    opts = Keyword.merge(base, opts)
    id = make_ref()
    start_supervised!(Supervisor.child_spec({SafetyOverdueCheck, opts}, id: id))
  end

  defp tick(pid) do
    assert_receive {:timer, ^pid, :tick, delay}
    send(pid, :tick)
    :sys.get_state(pid)
    delay
  end

  defp insert_case(schema, status, offset_seconds) do
    n = System.unique_integer([:positive])

    common = %{
      reporter_did: "did:web:private-reporter-#{n}",
      target_kind: "post",
      target_ref: "post:private-target-#{n}",
      reason_code: "private_reason_code",
      note: "private report content #{n}",
      source_url: "https://private-source.example/#{n}",
      signals: ["private_signal"],
      status: status,
      due_at: DateTime.add(@now, offset_seconds, :second),
      inserted_at: @now,
      updated_at: @now
    }

    attrs =
      case schema do
        SafetyEvent ->
          Map.merge(common, %{
            event_type: "report_content",
            subject_did: "did:web:private-subject-#{n}"
          })

        ForumHostReport ->
          Map.put(common, :board_id, "private-board-#{n}")
      end

    {1, [row]} = Repo.insert_all(schema, [attrs], returning: true, log: false)
    row
  end

  test "counts only open platform cases and board reports strictly past due", ctx do
    for schema <- [SafetyEvent, ForumHostReport] do
      insert_case(schema, "open", -1)
      insert_case(schema, "open", 0)
      insert_case(schema, "open", 3600)
      insert_case(schema, "actioned", -100)
      insert_case(schema, "dismissed", -100)
    end

    insert_case(ForumHostReport, "open", -7200)
    pid = start_check(ctx)

    log = capture_log(fn -> assert tick(pid) == 1 end)
    assert log =~ "ELIX_SAFETY_CASE_OVERDUE count=3 platform=1 board=2"

    :ets.insert(ctx.clock, {:now, DateTime.add(@now, 3600, :second)})

    assert SafetyQueue.check_all_overdue(DateTime.add(@now, 3600, :second)) ==
             %{count: 5, platform: 2, board: 3}

    expected_platform =
      Enum.count(Repo.all(SafetyEvent), &AnsibleRelay.ReportDetails.overdue?(&1, @now))

    expected_board =
      Enum.count(Repo.all(ForumHostReport), &AnsibleRelay.ReportDetails.overdue?(&1, @now))

    assert {expected_platform, expected_board} == {1, 2}
  end

  test "logs only aggregate counts and stays silent when nothing is overdue", ctx do
    pid = start_check(ctx)
    insert_case(SafetyEvent, "dismissed", -1)

    assert capture_log([level: :debug], fn -> tick(pid) end) == ""

    rows = [
      insert_case(SafetyEvent, "open", -1),
      insert_case(ForumHostReport, "open", -1)
    ]

    log = capture_log([level: :debug], fn -> tick(pid) end)
    lines = log |> String.split("\n", trim: true)
    assert [line] = lines
    assert line =~ ~r/\[warning\] ELIX_SAFETY_CASE_OVERDUE count=2 platform=1 board=1\z/

    for row <- rows,
        value <- [
          row.reporter_did,
          row.target_ref,
          row.reason_code,
          row.note,
          row.source_url,
          "private_signal",
          "private-subject",
          "private-board"
        ] do
      refute log =~ value
    end
  end

  test "scheduled and admin checks share the hourly throttle", ctx do
    insert_case(ForumHostReport, "open", -100_000)
    # Use the current time for admin requests in one direction by shifting rows.
    Repo.update_all(ForumHostReport, [set: [due_at: DateTime.add(DateTime.utc_now(), -60)]],
      log: false
    )

    platform = insert_case(SafetyEvent, "open", -1)

    Repo.update_all(
      from(e in SafetyEvent, where: e.id == ^platform.id),
      [set: [due_at: DateTime.add(DateTime.utc_now(), -60)]],
      log: false
    )

    now = DateTime.utc_now()
    :ets.insert(ctx.clock, {:now, now})
    System.put_env("ELIX_SAFETY_ADMIN_DIDS", @admin)
    pid = start_check(ctx)

    first = capture_log(fn -> SafetyQueue.notify(%{}, @admin) end)
    assert first =~ "ELIX_SAFETY_CASE_OVERDUE count=2 platform=1 board=1"

    :ets.insert(ctx.clock, {:now, DateTime.add(now, 3599, :second)})
    refute capture_log(fn -> tick(pid) end) =~ "ELIX_SAFETY_CASE_OVERDUE"

    :ets.insert(ctx.clock, {:now, DateTime.add(now, 3600, :second)})

    assert capture_log(fn -> tick(pid) end) =~
             "ELIX_SAFETY_CASE_OVERDUE count=2 platform=1 board=1"

    :persistent_term.put(@key, System.system_time(:second))

    admin_log =
      capture_log(fn ->
        assert SafetyQueue.check_overdue() == 1
        assert SafetyQueue.notify(%{}, @admin).safety_overdue == 1
      end)

    refute admin_log =~ "ELIX_SAFETY_CASE_OVERDUE"
  end

  test "board-only overdue cases are reported by admin checks", _ctx do
    insert_case(ForumHostReport, "open", -1)

    Repo.update_all(ForumHostReport, [set: [due_at: DateTime.add(DateTime.utc_now(), -60)]],
      log: false
    )

    log = capture_log(fn -> assert SafetyQueue.check_overdue() == 0 end)
    assert log =~ "ELIX_SAFETY_CASE_OVERDUE count=1 platform=0 board=1"
  end

  test "is disabled in tests and does not schedule or run when disabled", ctx do
    assert Application.get_env(:ansible_relay, :safety_overdue_check)[:enabled] == false
    supervised = Process.whereis(SafetyOverdueCheck)
    assert is_pid(supervised)
    assert SafetyOverdueCheck.run_now(supervised) == :disabled

    parent = self()
    insert_case(SafetyEvent, "open", -1)

    pid =
      start_supervised!(
        Supervisor.child_spec(
          {SafetyOverdueCheck,
           [
             name: nil,
             check: fn _ -> send(parent, :unexpected_check) end,
             timer: fn _, _, _ -> send(parent, :unexpected_timer) end
           ]},
          id: :disabled_default
        )
      )

    assert SafetyOverdueCheck.run_now(pid) == :disabled
    send(pid, :tick)
    :sys.get_state(pid)
    refute_received :unexpected_check
    refute_received :unexpected_timer

    disabled = start_check(ctx, enabled: false)
    assert SafetyOverdueCheck.run_now(disabled) == :disabled
    refute_received {:timer, ^disabled, :tick, _}
  end

  test "uses configured interval and optional jitter", ctx do
    config =
      Application.get_env(:ansible_relay, :safety_overdue_check)
      |> Keyword.merge(enabled: true, interval_ms: 120_000, jitter_ms: 5_000)

    Application.put_env(:ansible_relay, :safety_overdue_check, config)
    parent = self()

    pid =
      start_supervised!(
        Supervisor.child_spec(
          {SafetyOverdueCheck,
           [
             name: nil,
             clock: fn -> @now end,
             random: fn upper ->
               send(parent, {:random_upper, upper})
               upper
             end,
             timer: fn pid, msg, delay ->
               send(parent, {:timer, pid, msg, delay})
               make_ref()
             end
           ]},
          id: :configured_interval
        )
      )

    assert_receive {:random_upper, 5001}
    assert tick(pid) == 5_001
    assert tick(pid) == 125_000
    assert_receive {:timer, ^pid, :tick, 125_000}

    no_jitter = start_check(ctx, interval_ms: 42_000, jitter_ms: 0)
    assert tick(no_jitter) == 1
    assert tick(no_jitter) == 42_000
  end

  test "defaults and runtime environment configuration" do
    for env <- [:prod, :dev] do
      config = Config.Reader.read!("config/config.exs", env: env)

      assert get_in(config, [:ansible_relay, :safety_overdue_check]) ==
               [enabled: true, interval_ms: 3_600_000, jitter_ms: 0]
    end

    test_config = Config.Reader.read!("config/config.exs", env: :test)
    assert test_config[:ansible_relay][:safety_overdue_check][:enabled] == false

    names = ~w(
      ELIX_SAFETY_OVERDUE_CHECK_ENABLED
      ELIX_SAFETY_OVERDUE_CHECK_INTERVAL_MS
      ELIX_SAFETY_OVERDUE_CHECK_JITTER_MS
    )

    old = Map.new(names, &{&1, System.get_env(&1)})

    try do
      System.put_env("ELIX_SAFETY_OVERDUE_CHECK_ENABLED", "true")
      System.put_env("ELIX_SAFETY_OVERDUE_CHECK_INTERVAL_MS", "60000")
      System.put_env("ELIX_SAFETY_OVERDUE_CHECK_JITTER_MS", "1000")

      runtime = Config.Reader.read!("config/runtime.exs", env: :test)

      assert runtime[:ansible_relay][:safety_overdue_check] ==
               [enabled: true, interval_ms: 60_000, jitter_ms: 1_000]

      System.put_env("ELIX_SAFETY_OVERDUE_CHECK_ENABLED", "false")
      runtime = Config.Reader.read!("config/runtime.exs", env: :dev)
      assert runtime[:ansible_relay][:safety_overdue_check][:enabled] == false
    after
      Enum.each(old, fn
        {name, nil} -> System.delete_env(name)
        {name, value} -> System.put_env(name, value)
      end)
    end
  end

  test "invalid configuration disables the job without crashing", ctx do
    parent = self()

    log =
      capture_log(fn ->
        pid = start_check(ctx, interval_ms: 0)
        assert Process.alive?(pid)
        assert SafetyOverdueCheck.run_now(pid) == :disabled
        send(parent, {:invalid_pid, pid})
      end)

    assert_received {:invalid_pid, pid}
    refute_received {:timer, ^pid, :tick, _}
    assert log =~ "invalid_config"
  end

  test "database errors, exceptions, exits and throws do not crash or leak details", ctx do
    insert_case(SafetyEvent, "open", -1)
    pid = start_check(ctx)

    Ecto.Adapters.SQL.query!(
      Repo,
      "ALTER TABLE forum_host_reports RENAME TO b1d_hidden_reports",
      [],
      log: false
    )

    log = capture_log(fn -> tick(pid) end)
    assert log =~ "ELIX_SAFETY_OVERDUE_CHECK_FAILED kind=error"
    refute log =~ "ELIX_SAFETY_CASE_OVERDUE"
    assert Process.alive?(pid)

    Ecto.Adapters.SQL.query!(
      Repo,
      "ALTER TABLE b1d_hidden_reports RENAME TO forum_host_reports",
      [],
      log: false
    )

    # The next scheduled check recovers and emits the alert.
    assert capture_log(fn -> tick(pid) end) =~ "ELIX_SAFETY_CASE_OVERDUE count=1"

    for failure <- [
          fn _ -> raise "did:web:secret-error" end,
          fn _ -> exit({:sandbox, "did:web:secret-error"}) end,
          fn _ -> throw("did:web:secret-error") end
        ] do
      worker = start_check(ctx, check: failure)

      failure_log =
        capture_log(fn ->
          assert SafetyOverdueCheck.run_now(worker) == {:error, :check_failed}
          tick(worker)
        end)

      assert failure_log =~ "ELIX_SAFETY_OVERDUE_CHECK_FAILED"
      refute failure_log =~ "secret-error"
      assert Process.alive?(worker)
      assert_receive {:timer, ^worker, :tick, _}
    end
  end

  test "survives a sandbox ownership error", ctx do
    pid = start_check(ctx)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual)

    log =
      capture_log(fn ->
        assert SafetyOverdueCheck.run_now(pid) == {:error, :check_failed}
      end)

    assert log =~ "ELIX_SAFETY_OVERDUE_CHECK_FAILED"
    assert Process.alive?(pid)
    assert Process.alive?(Process.whereis(AnsibleRelay.Supervisor))
  end
end
