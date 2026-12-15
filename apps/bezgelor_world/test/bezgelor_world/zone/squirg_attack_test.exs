defmodule BezgelorWorld.Zone.SquirgAttackTest do
  @moduledoc """
  "The Squirg and I" (Exile 8811, objective 15814; Dominion 8817, objective 15823), Whitevale
  (#2224, #1169). The objective asks for ten successes of "Squirg Attack!" (Spell4 45285 / 45317).
  The spell's one effect is a Fluff aura on its caster ("Your Squirg is attacking a member of the
  opposite faction!") that lasts until removed (Spell4Effects 105307 / 105406: duration 0, flags
  0x2), and its cast prerequisite (18877 / 18889) asks that the caster is not under that same
  aura. The client reads the prerequisite and greys the quest action out, so each step here asks
  it, as the client does, before it presses.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Spell.Prerequisite

  @world 51
  @giver_spot {3996.8, -961.9, 379.1}
  @receiver 46_670
  # The middle of the Blasted Fields' troops; every one of them is within 250 m.
  @field {3750.0, -965.0, 200.0}

  @exile %{
    quest: 8811,
    spell: 45_285,
    prerequisite: 18_877,
    targets: [25_028, 24_309],
    character: [level: 25, faction_id: 167, race: 1]
  }
  @dominion %{
    quest: 8817,
    spell: 45_317,
    prerequisite: 18_889,
    targets: [24_033],
    character: [level: 25, faction_id: 166, race: 1]
  }

  setup do
    # A used unit counts again after its respawn period (300 s): the Dominion side has eight
    # Road Warriors for ten uses.
    BezgelorCore.TimeScale.put_factor!(30)
    on_exit(fn -> BezgelorCore.TimeScale.put_factor!(1) end)

    zone = start_zone(world_id: @world, instance_id: 852_000 + System.unique_integer([:positive]))
    {:ok, zone: zone}
  end

  for {name, side} <- [{"Exile", :exile}, {"Dominion", :dominion}] do
    @tag timeout: 300_000
    test "#{name}: the quest action works on target after target, to 10/10 and the hand-in", %{
      zone: zone
    } do
      side = side(unquote(side))
      {id, guid} = accepted(zone, side)

      for n <- 1..10 do
        use_action(zone, guid, side, n)

        assert eventually(fn -> progress(id, side) == n end, 5_000),
               "use #{n}: the objective reads #{progress(id, side)}"
      end

      [spawn | _] = Enum.filter(DesignedSpawns.for_world(@world), &(&1.creature_id == @receiver))
      Instance.update_entity_position(zone, guid, List.to_tuple(spawn.position))
      Instance.quest_complete(zone, guid, side.quest, 0, false)

      assert eventually(fn -> quest(id, side).state == 3 end, 5_000),
             "handed in: #{inspect(quest(id, side))}"
    end
  end

  test "the target dies right after the squirg was sent: the action is ready again", %{zone: zone} do
    {_id, guid} = accepted(zone, @exile)
    target = use_action(zone, guid, @exile, 1)
    damage(zone, target, guid, 1_000_000_000)
    assert ready?(zone, guid, @exile, 15_000)
  end

  test "a player who logs back in with the squirg out can send it again", %{zone: zone} do
    {id, guid} = accepted(zone, @exile)
    used = use_action(zone, guid, @exile, 1)
    assert eventually(fn -> progress(id, @exile) == 1 end, 5_000)

    Instance.leave(zone, guid)

    guid =
      enter(zone, connection(),
        id: id,
        position: @field,
        health: 50_000_000,
        character: @exile.character
      )

    assert ready?(zone, guid, @exile, 1_000)
    use_action(zone, guid, @exile, 2, [used])
    assert eventually(fn -> progress(id, @exile) == 2 end, 5_000)
  end

  test "a second player can send theirs at the same target", %{zone: zone} do
    {one, guid_one} = accepted(zone, @exile)
    {two, guid_two} = accepted(zone, @exile)
    target = use_action(zone, guid_one, @exile, 1)
    press(zone, guid_two, @exile, target)
    assert eventually(fn -> progress(one, @exile) == 1 and progress(two, @exile) == 1 end, 5_000)
  end

  defp side(:exile), do: @exile
  defp side(:dominion), do: @dominion

  # A player who took the quest from the Odd Squirg.
  defp accepted(zone, side) do
    id = 73_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    guid =
      enter(zone, connection(),
        id: id,
        position: @giver_spot,
        health: 50_000_000,
        character: side.character
      )

    Instance.quest_accept(zone, guid, side.quest)

    assert eventually(fn -> match?(%{state: 1}, quest(id, side)) end, 5_000),
           "accepted from the Odd Squirg"

    {id, guid}
  end

  # Press the quest action on a unit it can still be used on, once the client offers it.
  defp use_action(zone, guid, side, n, used \\ []) do
    assert ready?(zone, guid, side, 15_000),
           "use #{n}: the client greys the action out, the player is still under #{side.spell}: " <>
             inspect(Instance.spell_state(zone, guid).auras)

    target = eventually(fn -> target(zone, guid, side, used) end, 15_000)
    assert target, "use #{n}: no unit left to use it on"
    press(zone, guid, side, target.entity.guid)
    assert_receive {:sent, :server_spell_go, _, _}, 5_000
    target.entity.guid
  end

  defp press(zone, guid, side, target) do
    %{entity: %{position: {x, y, z}}} = Enum.find(units(zone, side), &(&1.entity.guid == target))
    Instance.update_entity_position(zone, guid, {x + 2.0, y, z})

    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: side.spell,
      target_id: target,
      client_cast_id: 5
    })
  end

  defp target(zone, guid, side, used) do
    hidden = MapSet.union(Instance.hidden_units(zone, guid), MapSet.new(used))
    Enum.find(units(zone, side), &(not MapSet.member?(hidden, &1.entity.guid)))
  end

  defp units(zone, side), do: Enum.flat_map(side.targets, &creatures_of(zone, &1, @field))

  # The client's own check (Spell4.prerequisiteIdCasterCast).
  defp ready?(zone, guid, side, timeout) do
    eventually(
      fn ->
        auras = Enum.map(Instance.spell_state(zone, guid).auras, & &1.spell4_id)
        Prerequisite.met?(side.prerequisite, %{auras: auras})
      end,
      timeout
    )
  end

  defp quest(id, side), do: get_in(MemoryStore.dump(id), [:quests, side.quest])
  defp progress(id, side), do: hd(quest(id, side).objectives)
end
