defmodule BezgelorWorld.Zone.DataLossTest do
  @moduledoc """
  Data Loss (6810, Ellevar, Meadow Point): reports 463, 525, 652, 1687, 1688 ("kill the dude to recover stolen data and
  didn't progress", "clicking on the first poi makes it vanish, nothing else shows up", "there is no stolen data").

  Objective 11572 "Recover the stolen data" (use Creature2 31924), then 11573 "Kill Brinlanya Moonstone" (31923, flags 7:
  sequential, after the recovery); both on marker WorldLocation2 24587. The stolen data's `prerequisiteIdAnimState` is
  Prerequisite 11604: CreatureWithinDistance (31) not equal, creature 31923, 128 m. So the client offers the data only while
  Brinlanya is not within 128 m; but the designed spawn of 31923 (`designed_spawns.json`, role kill, on the same marker)
  stands 3 m from it. Players had to kill her first (no credit: her step is after the recovery), use the data while she was
  dead, and kill her again at her respawn.

  Brinlanya is now shown only to a player on her step (designed gate, `Zone.VisibilityGates`): before the recovery she is
  not there, as the data's prerequisite asks; after it she is, for the kill.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.{Instance, VisibilityGates}

  @quest 6810
  @data 31_924
  @thief 31_923
  @at {-2303.0, -924.3, -405.0}

  defp log(objectives, state \\ 1),
    do: QuestLog.new([%{id: @quest, state: state, flags: 2, objectives: objectives, reset: nil}])

  # The data (unit 1) and Brinlanya (unit 0) at the marker.
  defp zone,
    do: %{
      creatures: %{0 => %{entity: %{creature_id: @thief}}, 1 => %{entity: %{creature_id: @data}}}
    }

  defp hidden(log), do: VisibilityGates.hidden(zone(), VisibilityGates.index(zone()), log)

  describe "Brinlanya Moonstone (31923) is there only for her step" do
    test "before the stolen data is recovered she is not shown, so the client offers the data (Prerequisite 11604)" do
      assert MapSet.member?(hidden(log([0, 0])), 0)
    end

    test "after the recovery she is shown, for the kill" do
      refute MapSet.member?(hidden(log([1, 0])), 0)
    end

    test "with the quest achieved, handed in or not taken she is not shown" do
      assert MapSet.member?(hidden(log([1, 1], 2)), 0)
      assert MapSet.member?(hidden(log([1, 1], 3)), 0)
      assert MapSet.member?(hidden(QuestLog.new()), 0)
    end
  end

  describe "controls" do
    test "with the switch off she is shown as before" do
      Application.put_env(:bezgelor_world, :step_gates_off, [@thief])
      on_exit(fn -> Application.delete_env(:bezgelor_world, :step_gates_off) end)
      refute MapSet.member?(hidden(log([0, 0])), 0)
    end

    test "the stolen data keeps its own gate (11579) and the Levian Bay gate its designed one" do
      assert VisibilityGates.gate(@data) == 11_579
      assert VisibilityGates.gate(26_859) == 19_516
    end

    test "killing Brinlanya after the recovery completes the quest; before it, nothing counts",
         %{} do
      id = 72_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      for {before, expected} <- [{[0, 0], [0, 0]}, {[1, 0], [1, 1]}] do
        MemoryStore.save_quest(id, %{
          id: @quest,
          state: 1,
          flags: 2,
          objectives: before,
          reset: nil
        })

        zone = start_zone(world_id: 963_000 + System.unique_integer([:positive]))

        guid =
          enter(zone, connection(),
            id: id,
            position: @at,
            character: [level: 22, faction_id: 166],
            health: 10_000
          )

        collect_packets(200)

        {:ok, thief} = Instance.spawn_creature(zone, 1, {-2302.304, -924.348, -405.219})

        :ok =
          Instance.update_creature(zone, thief, fn c ->
            c
            |> Map.put(:entity, %{c.entity | creature_id: @thief, health: 100, level: 22})
            |> Map.put(:spawn_def, %{faction1: 171, faction2: 171, entity_type: 0})
          end)

        Instance.damage_creature(zone, thief, guid, 100_000)
        Process.sleep(1_000)
        assert get_in(MemoryStore.dump(id), [:quests, @quest, :objectives]) == expected
        Instance.leave(zone, guid)
      end
    end
  end
end
