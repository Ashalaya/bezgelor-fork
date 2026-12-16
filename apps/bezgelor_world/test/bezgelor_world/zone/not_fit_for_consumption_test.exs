defmodule BezgelorWorld.Zone.NotFitForConsumptionTest do
  @moduledoc """
  "Not Fit For Consumption" (3901, Dominion, Auroria, Cubig Farms; report 217, issue 1095):
  after speaking with the Associate Cloning Operator (26664, objective 9034) the player uses
  the Cloning Controls (13717, objective 5081, activate spell 31722 "Generic Quest Spell - 2 sec
  Activate") and then kills the clone, Cubig Squared (13714, objective 5082, marker
  WorldLocation2 45428). The report: the console was used and objective 5082 stood at 0/1, but
  no clone was there to kill.

  The activate spell has no summon effect (Spell4Effects 59264, type 7, and nothing else), so
  the clone is not in the client's data as a spawn of the console; `designed_spawns.json`
  stands it at the kill marker.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @quest 3901
  @controls 13_717
  @clone 13_714
  # creature_spawns.json, the Cloning Controls
  @console {-2076.48, -875.9, -2012.66}
  # WorldLocation2 45428, the kill marker of objective 5082
  @marker {-2069.491, -876.089, -2018.234}
  # where the reporter stood
  @reported {-2071.0, -876.1, -2022.8}

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp quest(id, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp objectives(id), do: get_in(MemoryStore.dump(id), [:quests, @quest, :objectives])

  # A Dominion (166) Esper at level 13, as reported.
  defp auroria(id, at) do
    zone = start_zone(world_id: 22, instance_id: 800_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: 13, faction_id: 166, class: 4],
        health: 100_000
      )

    collect_packets(200)
    {zone, guid}
  end

  defp visible_clones(zone, guid) do
    hidden = Instance.hidden_units(zone, guid)

    zone
    |> creatures_of(@clone, @marker, 40.0)
    |> Enum.reject(&MapSet.member?(hidden, &1.entity.guid))
  end

  test "using the Cloning Controls credits the step, and a clone the player sees stands to be killed",
       %{id: id} do
    quest(id, [1, 0, 0])
    {zone, guid} = auroria(id, @console)

    assert [controls | _] = creatures_of(zone, @controls, @console, 5.0)
    Instance.activate_unit(zone, guid, controls.entity.guid, :cast, 1)

    assert eventually(fn -> objectives(id) == [1, 1, 0] end, 6_000),
           "using the controls did not credit objective 5081: #{inspect(objectives(id))}"

    assert [clone | _] = eventually(fn -> visible_clones(zone, guid) end, 3_000),
           "no Cubig Squared in view of the player after using the controls"

    assert clone.entity.health > 0
  end

  test "the player standing where the report was filed sees the clone and killing it finishes the quest",
       %{id: id} do
    quest(id, [1, 1, 0])
    {zone, guid} = auroria(id, @reported)

    assert [clone | _] = visible_clones(zone, guid),
           "no Cubig Squared in view of a player at the step"

    assert {:ok, :killed, _} = damage(zone, clone.entity.guid, guid, 10_000_000)

    assert eventually(fn -> objectives(id) == [1, 1, 1] end, 5_000),
           "killing the clone did not credit objective 5082: #{inspect(objectives(id))}"
  end
end
