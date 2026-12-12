defmodule BezgelorWorld.Perf.AggroFlyerFactTest do
  # async: false: call counting is global to the node.
  use ExUnit.Case, async: false

  alias BezgelorCore.{AI, Entity}
  alias BezgelorData.Store
  alias BezgelorWorld.Zone.{CorpseFall, CreatureCombat}

  # A captured spawn as an idle creature, as the aggro scan cache test builds it.
  defp captured(world_id, creature_id) do
    {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(world_id)
    spawn = Enum.find(spawns, &(&1.creature_id == creature_id))

    %{
      entity: %Entity{
        guid: 1,
        type: :creature,
        creature_id: creature_id,
        display_info: spawn.display_info,
        faction: spawn.faction1,
        level: 11,
        position: {0.0, 0.0, 0.0},
        health: 1000,
        max_health: 1000
      },
      ai: AI.new({0.0, 0.0, 0.0}, wander_enabled: false),
      spawn_def: %{faction1: spawn.faction1, faction2: spawn.faction2, entity_type: 0}
    }
  end

  defp player(faction, world_id) do
    %{
      position: {3.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: faction,
      level: 11,
      alive?: true,
      connection: nil,
      world_id: world_id
    }
  end

  test "the kept facts say whether the creature flies, and the scan asks its row no more" do
    # A Shellback (world 22) and a scripted Stormwing Striker (world 51): both pick the player.
    cases = [
      {captured(22, 30_149), %{10 => player(166, nil)}},
      {Map.put(captured(51, 23_679), :script_flags, %{}), %{10 => player(167, 51)}}
    ]

    for {state, players} <- cases do
      kept = CreatureCombat.with_aggro_scan(state)
      assert kept.aggro_scan.flyer? == CorpseFall.flyer?(state.entity.creature_id)

      mfa = {CorpseFall, :flyer?, 1}
      :erlang.trace_pattern(mfa, true, [:call_count])
      assert CreatureCombat.aggro_target(kept, players, {0.0, 0.0, 0.0}) == 10
      {:call_count, calls} = :erlang.trace_info(mfa, :call_count)
      :erlang.trace_pattern(mfa, false, [:call_count])

      assert calls == 0
    end
  end

  test "with the kept facts a flyer test is not made at all by the scan" do
    state = captured(22, 30_149)
    kept = CreatureCombat.with_aggro_scan(state)
    mfa = {Store, :get_creature_full, 1}
    :erlang.trace_pattern(mfa, true, [:call_count])
    assert CreatureCombat.aggro_target(kept, %{10 => player(166, nil)}, {0.0, 0.0, 0.0}) == 10
    {:call_count, calls} = :erlang.trace_info(mfa, :call_count)
    :erlang.trace_pattern(mfa, false, [:call_count])

    assert calls == 0
  end
end
