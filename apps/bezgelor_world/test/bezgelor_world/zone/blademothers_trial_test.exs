defmodule BezgelorWorld.Zone.BlademothersTrialTest do
  @moduledoc """
  Blademother's Refuge (6371, Wilderrun): "Defeat all of Tresayne's best Torine warriors to pass the final trial"
  (QuestObjective 14704) is the CompleteEvent of public event 452, which PublicEvent.tbl does not have, so its marker
  (WorldLocation2 32819, the crystal in the centre of the arena) stood in for it and the step was done on walking up
  to the crystal, with no fight. The Torine trials (`Scripts.BlademothersTrial`) run instead: three waves of the
  quest's own "Q6371 - Sanct of Maiden Holdout" units, and the step is done when the third falls.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.TestHelpers, only: [wait_until: 2]

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.BlademothersTrial

  @quest 6371
  # WorldLocation2 32819, the arena's crystal.
  @site {1254.028564, -753.62738, -3156.219727}
  # Inside the arena, a few metres from the crystal: a player who walks up to it.
  @approach {1258.0, -753.63, -3152.0}
  # Well outside the arena.
  @away {1254.03, -753.63, -3096.22}
  @waves [
    [40_980],
    [40_963, 40_970, 40_971],
    [40_972, 40_973, 40_978]
  ]
  @all Enum.concat(@waves)

  setup do
    id = 72_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, zone: start_zone(scripts: [{:map, :all, BlademothersTrial, nil}]), id: id}
  end

  defp quest(id, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        checklist: %{},
        reset: nil
      })

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  defp alive(zone, ids, position \\ @site),
    do: for(id <- ids, c <- creatures_of(zone, id, position, 40.0), c.entity.health > 0, do: c)

  defp wave(zone, index), do: alive(zone, Enum.at(@waves, index))

  defp count(zone, index), do: length(wave(zone, index))

  defp kill(zone, index, player),
    do: for(c <- wave(zone, index), do: damage(zone, c.entity.guid, player, 10_000_000))

  test "the trial is bound to Wilderrun, and the crystal no longer does its step" do
    assert {BlademothersTrial, nil} in Registry.lookup(:map, 22)
    assert BlademothersTrial.handles?(14_704)
    refute BlademothersTrial.handles?(14_703)
    assert [%{world: 22, position: @site}] = BlademothersTrial.sites()

    # The site is the objective's marker.
    assert {:ok, marker} = Store.get_world_location(32_819)
    assert {marker.position0, marker.position1, marker.position2} == @site

    {:ok, info} = Info.get(@quest)
    trial = Enum.at(info.objectives, 1)
    assert trial.id == 14_704 and trial.type == 25 and trial.data == 452
    assert 32_819 in trial.locations
    refute ObjectiveRules.event_stand_in?(trial)
    refute ObjectiveRules.location_objective?(trial)
  end

  test "a player on the step is met by the Torine trials, not by a completed step", %{
    id: id,
    zone: zone
  } do
    quest(id, [1, 0])

    player =
      enter(zone, connection(),
        id: id,
        position: @approach,
        character: [level: 37],
        health: 5_000_000
      )

    Instance.player_moved(zone, player, @site, nil)

    assert wait_until(fn -> count(zone, 0) == 3 end, 8_000),
           "no first wave: #{inspect(script_errors(zone))}"

    # The crystal itself does nothing: the step waits for the third wave.
    assert count(zone, 1) == 0 and count(zone, 2) == 0
    assert objectives(id) == [1, 0]
    assert script_errors(zone) == []
  end

  test "the waves come in order, and the step is done when the third falls", %{id: id, zone: zone} do
    quest(id, [1, 0])

    player =
      enter(zone, connection(),
        id: id,
        position: @approach,
        character: [level: 37],
        health: 5_000_000
      )

    Instance.player_moved(zone, player, @site, nil)
    assert wait_until(fn -> count(zone, 0) == 3 end, 8_000), "no first wave"

    kill(zone, 0, player)
    # The next wave waits out the pause, so it is not there at once.
    wait_until(fn -> count(zone, 0) == 0 end, 2_000)
    assert count(zone, 1) == 0

    assert wait_until(fn -> count(zone, 1) == 3 end, 20_000),
           "no second wave after the first died"

    assert Enum.sort(Enum.uniq(for(c <- wave(zone, 1), do: c.entity.creature_id))) ==
             Enum.at(@waves, 1)

    kill(zone, 1, player)
    wait_until(fn -> count(zone, 1) == 0 end, 2_000)
    assert count(zone, 2) == 0

    assert wait_until(fn -> count(zone, 2) == 3 end, 20_000),
           "no third wave after the second died"

    assert Enum.sort(Enum.uniq(for(c <- wave(zone, 2), do: c.entity.creature_id))) ==
             Enum.at(@waves, 2)

    assert objectives(id) == [1, 0]

    kill(zone, 2, player)
    assert wait_until(fn -> objectives(id) == [1, 1] end, 8_000), inspect(objectives(id))
    assert script_errors(zone) == []
  end

  test "nothing comes before Deathbringer Sybil's talk is done", %{id: id, zone: zone} do
    quest(id, [0, 0])

    player = enter(zone, connection(), id: id, position: @approach, character: [level: 37])
    Instance.player_moved(zone, player, @site, nil)

    refute eventually(fn -> alive(zone, @all) != [] end, 5_000), "a wave came before the talk"
    assert objectives(id) == [0, 0]
    assert script_errors(zone) == []
  end

  test "a player leaving the arena sends the living wave away", %{id: id, zone: zone} do
    quest(id, [1, 0])

    player =
      enter(zone, connection(),
        id: id,
        position: @approach,
        character: [level: 37],
        health: 5_000_000
      )

    Instance.player_moved(zone, player, @site, nil)
    assert wait_until(fn -> count(zone, 0) == 3 end, 8_000), "no first wave"

    Instance.player_moved(zone, player, @away, nil)

    assert wait_until(fn -> alive(zone, @all) == [] end, 8_000),
           "the wave stayed after the player left"

    assert objectives(id) == [1, 0]
    assert script_errors(zone) == []
  end
end
