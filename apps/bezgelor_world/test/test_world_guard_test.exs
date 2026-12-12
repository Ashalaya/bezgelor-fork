defmodule BezgelorWorld.TestWorldGuardTest do
  @moduledoc """
  The test world's per-instance settings and guard rails (docs/design/test-world.md, "Guard
  rails"): Arboria runs as `INSTANCE_NAME=arboria` with `INSTANCE_DISPOSABLE=1`, every account
  holds Tester there by default (never stored), and it refuses to start as live or on live's
  database.
  """
  use ExUnit.Case, async: false

  @moduletag :no_client_data

  alias BezgelorDb.Authorization.DefaultRoles
  alias BezgelorWorld.TestWorldGuard

  @runtime Path.expand("../../../config/runtime.exs", __DIR__)

  # Arboria as the runbook sets it up.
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

  # Live (Bezgelor): login servers, serves the handoff, not disposable.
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

  describe "the boot check" do
    test "starts Arboria as set up, and live as before" do
      assert TestWorldGuard.check(arboria()) == :ok
      assert TestWorldGuard.check(live()) == :ok
      assert TestWorldGuard.check(%{live() | handoff_serving: false, label: nil}) == :ok
    end

    test "refuses a test world pointing at live's database (no disposable marker)" do
      assert {:error, msg} =
               TestWorldGuard.check(%{
                 arboria()
                 | database_marked: fn -> false end,
                   database: fn -> "bezgelor" end
               })

      assert msg =~ ~s(database "bezgelor" is not marked disposable)
      assert msg =~ "mark_disposable"
    end

    test "an unreadable marker counts as absent" do
      assert {:error, _} =
               TestWorldGuard.check(%{arboria() | database_marked: fn -> raise "down" end})
    end

    test "refuses a handoff client that is not marked disposable" do
      assert {:error, msg} = TestWorldGuard.check(%{arboria() | disposable: false})
      assert msg =~ "INSTANCE_DISPOSABLE=1"
    end

    test "refuses INSTANCE_DISPOSABLE on live or on a production-named node" do
      assert {:error, msg} = TestWorldGuard.check(%{live() | disposable: true})
      assert msg =~ "production"
      assert {:error, _} = TestWorldGuard.check(%{arboria() | label: nil})
      assert {:error, msg} = TestWorldGuard.check(%{arboria() | start_auth: true})
      assert msg =~ "START_AUTH=off"
      assert {:error, _} = TestWorldGuard.check(%{arboria() | start_realm: true})
      assert {:error, msg} = TestWorldGuard.check(%{arboria() | handoff_serving: true})
      assert msg =~ "HANDOFF_REALMS"
    end
  end

  describe "default roles on a disposable instance" do
    test "Arboria (disposable, any name) may give every account Tester; a non-disposable arboria may not" do
      keys = fn "Tester" -> ["tester.tools"] end
      assert DefaultRoles.check(:prod, "arboria", ["Tester"], keys, true) == :ok
      assert {:error, _} = DefaultRoles.check(:prod, "arboria", ["Tester"], keys, false)
      assert {:error, _} = DefaultRoles.check(:prod, "arboria", ["Tester"], keys)
      # Unchanged: testing and staging by name.
      assert DefaultRoles.check(:prod, "testing", ["Tester"], keys) == :ok
    end

    test "the disposable allowance never covers entry to the test world from live" do
      keys = fn "PTR Tester" -> ["testing.enter"] end
      assert {:error, _} = DefaultRoles.check(:prod, "production", ["PTR Tester"], keys, false)
    end
  end

  describe "config/runtime.exs" do
    setup do
      names = ~w(INSTANCE_NAME INSTANCE_DEFAULT_ROLES INSTANCE_DISPOSABLE)
      saved = for k <- names, do: {k, System.get_env(k)}

      on_exit(fn ->
        for {k, v} <- saved, do: if(v, do: System.put_env(k, v), else: System.delete_env(k))
      end)

      Enum.each(names, &System.delete_env/1)
    end

    defp instance_config do
      @runtime
      |> Config.Reader.read!(env: :dev, target: :host)
      |> get_in([:bezgelor_world, :instance])
    end

    test "INSTANCE_NAME=arboria with INSTANCE_DISPOSABLE=1: disposable, everyone Tester by default" do
      System.put_env("INSTANCE_NAME", "arboria")
      System.put_env("INSTANCE_DISPOSABLE", "1")
      config = instance_config()
      assert config[:name] == "arboria"
      assert config[:disposable] == true
      assert BezgelorCore.Realm.parse_roles(config[:default_roles]) == ["Tester"]
    end

    test "a disposable test world allows a new tester's ready-made characters before the churn alert" do
      System.put_env("INSTANCE_NAME", "arboria")
      System.put_env("INSTANCE_DISPOSABLE", "1")
      read = Config.Reader.read!(@runtime, env: :dev, target: :host)
      assert get_in(read, [:bezgelor_world, :abuse, :character_churn]) == {30, 60}

      System.delete_env("INSTANCE_DISPOSABLE")
      read = Config.Reader.read!(@runtime, env: :dev, target: :host)
      assert get_in(read, [:bezgelor_world, :abuse]) == nil
    end

    test "INSTANCE_NAME=arboria alone is neither disposable nor gives a default role" do
      System.put_env("INSTANCE_NAME", "arboria")
      config = instance_config()
      assert config[:disposable] == false
      assert BezgelorCore.Realm.parse_roles(config[:default_roles]) == []
    end

    test "BezgelorCore.Realm.disposable?/0 reads it" do
      saved = Application.get_env(:bezgelor_world, :instance)
      on_exit(fn -> Application.put_env(:bezgelor_world, :instance, saved) end)

      Application.put_env(:bezgelor_world, :instance, name: "arboria", disposable: true)
      assert BezgelorCore.Realm.disposable?()
      Application.put_env(:bezgelor_world, :instance, name: "production")
      refute BezgelorCore.Realm.disposable?()
    end
  end
end
