defmodule BezgelorWorld.Zone.HoldTheLineTest do
  @moduledoc """
  Hold the Line (4694, Galeras, GitHub #2055, report 2603): "Kill Stormwing Falkrin near $p(creature=17168)
  troopers in Crosswind Fields" (QuestObjective 16116) is the CompleteEvent of public event 111, "Criminal
  Enterprise: Overclock" of world 1323, so its marker (WorldLocation2 12649, where Trooper Vog stands) stood in
  and speaking with the assistant (16115) finished the quest with no fight. `Scripts.HoldTheLine` now sends
  three waves of the quest's Stormwing Strikers (23953) at the site, and the step is done when the third falls.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Zone.Instance

  @quest 4694
  # WorldLocation2 12649: the marker of both steps, where Trooper Vog (50904) stands.
  @site {6207.619629, -888.804382, -2818.613525}
  @attacker 23_953

  test "the fight step is no longer done by its marker" do
    {:ok, info} = Info.get(@quest)
    [speak, fight] = info.objectives
    assert speak.id == 16_115 and fight.id == 16_116
    assert fight.type == 25 and fight.data == 111
    assert fight.locations != []
    refute ObjectiveRules.event_stand_in?(fight)
  end

  describe "at Crosswind Fields" do
    setup do
      id = 71_100 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      # The map scripts of world 51 as production binds them (`Script.Registry`).
      scripts = for {module, args} <- Registry.lookup(:map, 51), do: {:map, :all, module, args}

      zone =
        start_zone(
          world_id: 51,
          instance_id: 810_000 + System.unique_integer([:positive]),
          scripts: scripts
        )

      {:ok, id: id, zone: zone}
    end

    test "a holder of the fight step is attacked, and the first wave does not finish it", %{
      id: id,
      zone: zone
    } do
      hold(id, [1, 0])

      enter(zone, connection(),
        id: id,
        position: @site,
        character: [level: 20],
        health: 5_000_000
      )

      assert eventually(fn -> length(wave(zone)) == 3 end, 6_000),
             "no wave: #{inspect(script_errors(zone))}"

      assert Enum.uniq(Enum.map(wave(zone), & &1.entity.creature_id)) == [@attacker]
      assert objectives(id) == [1, 0]
      assert script_errors(zone) == []
    end

    test "three waves come in order, and the third falling finishes the step", %{
      id: id,
      zone: zone
    } do
      hold(id, [1, 0])

      player =
        enter(zone, connection(),
          id: id,
          position: @site,
          character: [level: 20],
          health: 5_000_000
        )

      # Each wave comes 10 s after the one before falls (designed), so the wait is the pause and the walk in.
      for wave_number <- 1..2 do
        wait = if wave_number == 1, do: 6_000, else: 15_000

        assert eventually(fn -> length(wave(zone)) == 3 end, wait),
               "no wave #{wave_number}: #{inspect(script_errors(zone))}"

        assert objectives(id) == [1, 0], "wave #{wave_number} finished the step"
        assert Enum.uniq(Enum.map(wave(zone), & &1.entity.creature_id)) == [@attacker]
        for c <- wave(zone), do: damage(zone, c.entity.guid, player, c.entity.health + 10)

        assert eventually(fn -> wave(zone) == [] end, 5_000),
               "wave #{wave_number} outlived its death"
      end

      # The pause between the second and the third wave is designed (10 s).
      assert eventually(fn -> length(wave(zone)) == 3 end, 15_000),
             "no third wave: #{inspect(script_errors(zone))}"

      assert objectives(id) == [1, 0], "the third wave was not up before the step was done"
      for c <- wave(zone), do: damage(zone, c.entity.guid, player, c.entity.health + 10)

      assert eventually(fn -> objectives(id) == [1, 1] end, 5_000),
             "the third wave fell without finishing the step"

      assert script_errors(zone) == []
    end

    test "nothing comes before the assistant is spoken with", %{id: id, zone: zone} do
      hold(id, [0, 0])

      enter(zone, connection(), id: id, position: @site, character: [level: 20])

      Process.sleep(3_000)
      assert wave(zone) == []
      assert objectives(id) == [0, 0]
      assert script_errors(zone) == []
    end

    test "a holder who leaves sends the wave away", %{id: id, zone: zone} do
      hold(id, [1, 0])

      player =
        enter(zone, connection(),
          id: id,
          position: @site,
          character: [level: 20],
          health: 5_000_000
        )

      assert eventually(fn -> length(wave(zone)) == 3 end, 6_000),
             "no wave: #{inspect(script_errors(zone))}"

      {x, y, z} = @site
      :ok = Instance.update_entity_position(zone, player, {x + 60.0, y, z})

      assert eventually(fn -> wave(zone) == [] end, 6_000),
             "the wave stayed after the holder left"

      assert objectives(id) == [1, 0]
      assert script_errors(zone) == []
    end
  end

  defp hold(id, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  defp wave(zone) do
    Instance.creatures_in_range(zone, @site, 40.0, true)
    |> Enum.filter(&(&1.entity.creature_id == @attacker and &1.entity.health > 0))
  end
end
