defmodule BezgelorDb.DisposableGuardTest do
  @moduledoc """
  Review 2, P3: a test world on live's database must be refused **before anything is written**:
  before `BezgelorDb.Authorization.Sync` rewrites role permissions at boot, and before
  `BezgelorDb.Release.migrate/0` and `seed/0` (which the release and start scripts run first).
  """
  use BezgelorDb.DataCase, async: false
  @moduletag :no_client_data

  alias BezgelorDb.DisposableGuard

  # Arboria's facts as the runbook sets it up, and live's.
  defp arboria,
    do: %{
      disposable: true,
      label: "arboria",
      handoff_client: true,
      handoff_serving: false,
      start_auth: false,
      start_realm: false,
      database_marked: fn -> true end,
      database: fn -> "bezgelor_arboria" end
    }

  defp live,
    do: %{
      disposable: false,
      label: "production",
      handoff_client: false,
      handoff_serving: true,
      start_auth: true,
      start_realm: true,
      database_marked: fn -> flunk("live's database is never read for the marker") end,
      database: fn -> "bezgelor" end
    }

  test "the check: Arboria and live start; an unmarked database or a handoff client that is not disposable does not" do
    assert DisposableGuard.check(arboria()) == :ok
    assert DisposableGuard.check(live()) == :ok
    assert {:error, msg} = DisposableGuard.check(%{arboria() | database_marked: fn -> false end})
    assert msg =~ "not marked disposable"
    assert {:error, _} = DisposableGuard.check(%{arboria() | disposable: false})
  end

  test "the guard starts right after the Repo, before Authorization.Sync and anything else" do
    ids = Enum.map(BezgelorDb.Application.children(), &child_id/1)
    guard = Enum.find_index(ids, &(&1 == DisposableGuard))
    assert guard == Enum.find_index(ids, &(&1 == BezgelorDb.Repo)) + 1
    sync = Enum.find_index(ids, &(&1 == BezgelorDb.Authorization.Sync))
    assert sync == nil or guard < sync
  end

  test "as a child: :ignore when the node may start, a failed start (no Sync after it) when not" do
    assert :ignore = DisposableGuard.start_link(env: :prod, facts: live())

    assert_raise RuntimeError, ~r/refusing to start: .*not marked disposable/, fn ->
      DisposableGuard.start_link(
        env: :prod,
        facts: %{arboria() | database_marked: fn -> false end}
      )
    end

    # Nothing is checked in test.
    assert :ignore =
             DisposableGuard.start_link(env: :test, facts: %{arboria() | disposable: false})
  end

  describe "the release tasks refuse before writing" do
    setup do
      keys = [
        {:bezgelor_world, :config_env},
        {:bezgelor_world, :instance},
        {:bezgelor_protocol, :handoff},
        {:bezgelor_auth, :start_server},
        {:bezgelor_realm, :start_server}
      ]

      saved = for {app, key} <- keys, do: {app, key, Application.fetch_env(app, key)}

      on_exit(fn ->
        for {app, key, value} <- saved do
          case value do
            {:ok, v} -> Application.put_env(app, key, v)
            :error -> Application.delete_env(app, key)
          end
        end
      end)

      # A disposable test world whose DATABASE_URL names a database without the marker (this
      # test database stands in for live's).
      Application.put_env(:bezgelor_world, :config_env, :prod)
      Application.put_env(:bezgelor_world, :instance, name: "arboria", disposable: true)
      Application.delete_env(:bezgelor_protocol, :handoff)
      Application.put_env(:bezgelor_auth, :start_server, false)
      Application.put_env(:bezgelor_realm, :start_server, false)
      :ok
    end

    test "migrate/0, seed/0 and rollback/2" do
      refute BezgelorDb.DatabaseIdentity.marked_disposable?()

      tasks = [
        &BezgelorDb.Release.migrate/0,
        &BezgelorDb.Release.seed/0,
        fn -> BezgelorDb.Release.rollback(BezgelorDb.Repo, 20_261_208_120_000) end
      ]

      for task <- tasks do
        assert_raise RuntimeError, ~r/refusing to start: .*not marked disposable/, task
      end
    end

    test "mark_disposable/0 refuses a database in use (the env may name live's) and says what to do" do
      out =
        ExUnit.CaptureIO.capture_io(fn ->
          assert {:error, :not_new} = BezgelorDb.Release.mark_disposable()
        end)

      assert out =~ "already has tables"
      assert out =~ "bezgelor-instance wipe"
      refute BezgelorDb.DatabaseIdentity.marked_disposable?()
    end

    test "the mix guard task refuses too" do
      assert_raise RuntimeError, ~r/not marked disposable/, fn ->
        Mix.Tasks.Bezgelor.DisposableGuard.check!()
      end
    end
  end

  test "mix ecto.migrate, ecto.rollback and ecto.drop (and so ecto.reset) run the guard first" do
    aliases = Mix.Project.config()[:aliases]

    for task <- [:"ecto.migrate", :"ecto.rollback", :"ecto.drop"] do
      assert ["bezgelor.disposable_guard" | _] = List.wrap(aliases[task]), "#{task}"
      assert List.last(List.wrap(aliases[task])) == to_string(task)
    end

    assert ["ecto.drop" | _] = aliases[:"ecto.reset"]
  end

  defp child_id(%{id: id}), do: id
  defp child_id({module, _args}), do: module
  defp child_id(module) when is_atom(module), do: module
end
