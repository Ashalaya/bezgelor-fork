defmodule BezgelorWorld.Zone.CucarachaWreckTest do
  @moduledoc """
  The wreck of the Cucaracha, the rescue ship of "Contact with Thayd" (3673, Northern Wilds) that is
  shot down after it takes off: its three pieces (Creature2 13659-13661) and fires (13662) were in
  no world data, so the landing zone of Settler's Reach never showed it. They stand there now
  (`designed_scenery.json`), shown once 3673 is achieved or completed (prerequisite 3564,
  `BezgelorWorld.Zone.VisibilityGates`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.VisibilityGates

  @wreck [13_659, 13_660, 13_661, 13_662]
  @landing {4367.0, -746.0, -5605.0}
  @contact 3673

  test "three pieces and seven fires lie on the landing zone, each gated on 3673" do
    wreck = Enum.filter(DesignedSpawns.for_world(426), &(&1.creature_id in @wreck))
    assert length(wreck) == 10
    assert Enum.count(wreck, &(&1.creature_id == 13_662)) == 7

    for s <- wreck do
      [x, _, z] = s.position
      assert :math.sqrt((x - 4367.0) ** 2 + (z + 5605.0) ** 2) <= 25.0
      assert VisibilityGates.gate(s.creature_id) == 3564
    end

    log = fn state ->
      QuestLog.new([%{id: @contact, state: state, flags: 2, objectives: [], reset: nil}])
    end

    refute VisibilityGates.shown?(3564, QuestLog.new([]))
    refute VisibilityGates.shown?(3564, log.(QuestLog.state(:accepted)))
    assert VisibilityGates.shown?(3564, log.(QuestLog.state(:achieved)))
    assert VisibilityGates.shown?(3564, log.(QuestLog.state(:completed)))
  end

  test "a player sees the wreck once Contact with Thayd is achieved, not before" do
    id = 73_400 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone = start_zone(world_id: 426, instance_id: 856_000 + System.unique_integer([:positive]))

    pieces =
      Instance.creatures_in_range(zone, @landing, 30.0, true)
      |> Enum.filter(&(&1.entity.creature_id in @wreck))

    assert length(pieces) == 10

    guid =
      enter(zone, connection(),
        id: id,
        position: @landing,
        character: [level: 6, faction_id: 167]
      )

    hidden = fn -> Instance.hidden_units(zone, guid) end
    assert Enum.all?(pieces, &MapSet.member?(hidden.(), &1.entity.guid))

    {:ok, _} = Instance.quest_command(zone, guid, {:add, @contact})
    assert Enum.all?(pieces, &MapSet.member?(hidden.(), &1.entity.guid))

    {:ok, _} = Instance.quest_command(zone, guid, {:complete, @contact})

    assert eventually(
             fn -> Enum.all?(pieces, &(not MapSet.member?(hidden.(), &1.entity.guid))) end,
             3_000
           )
  end
end
