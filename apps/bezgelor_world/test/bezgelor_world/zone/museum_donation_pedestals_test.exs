defmodule BezgelorWorld.Zone.MuseumDonationPedestalsTest do
  @moduledoc """
  Issue #964 (reports 2103, 2119, 2144, 2145): "Museum donation quests (Warhammer, Positronic Chip) have no usable
  pedestal". The players stood in the New Imperial Museum of Illium with "Warhammer of Ugreth Foe-Breaker" (9143,
  objective 16499 at 0/1) or "Megadroid Positronic Chip" (9139, objective 16493 at 0/1) accepted and found nothing
  to place the relic on.

  One rule covers every museum donation quest: the capital-city quests (Quest2 `questCategoryId` 64 "Capital City -
  Thayd", 65 "Capital City - Illium") whose objective is an activate (QuestObjective type 12) of a "Relic Quest Obj"
  pedestal (its Creature2 id is the objective's `data`), 16 quests in the client tables, 9092 to 9148. Each pedestal
  must stand in its capital's museum, beside the relic quests' hand-in NPC (Artemis Zin 53616 in Illium, world 22;
  Dorian Walker 53439 in Thayd's Blue Horizon Museum, world 51), and using it with the quest accepted must complete
  the objective, through the normal path (ClientActivateUnitCast and the pedestal's activate spell 1817).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, MemoryStore}
  alias BezgelorWorld.Zone.Instance

  # QuestObjective type 12: activate a unit (the objective's `data` is its Creature2 id).
  @activate 12

  # Quest2 questCategoryId -> the capital's museum: world, the relic quests' hand-in NPC, a point in the museum, and
  # the faction of the capital's players.
  @museums %{
    64 => %{world: 51, receiver: 53_439, at: {4270.0, -664.388, -1655.0}, faction: 167},
    65 => %{world: 22, receiver: 53_616, at: {-3380.0, -1033.205, -1680.0}, faction: 166}
  }

  # The museum is one building: every pedestal stands within this distance of the hand-in NPC (the hand-in is at
  # one end of the hall: 73 m from the farthest pedestal in Thayd, 69 m in Illium).
  @museum_radius 100.0

  defp donation_quests do
    for row <- Store.list(:quests),
        id = Map.get(row, :id) || Map.get(row, :ID),
        {:ok, info} <- [Info.get(id)],
        museum = @museums[Info.field(info, :questCategoryId)],
        museum != nil,
        [%{type: @activate, data: pedestal, id: objective}] <- [info.objectives],
        do: %{quest: id, objective: objective, pedestal: pedestal, museum: museum}
  end

  defp progress(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :objectives])

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  test "the client tables name 16 museum donation quests, eight for each capital" do
    quests = donation_quests()
    assert length(quests) == 16
    assert Enum.count(quests, &(&1.museum.world == 22)) == 8
    assert Enum.count(quests, &(&1.museum.world == 51)) == 8
    assert 9139 in Enum.map(quests, & &1.quest)
    assert 9143 in Enum.map(quests, & &1.quest)
  end

  test "every museum donation pedestal stands in its museum and placing the relic completes the quest's objective" do
    zones =
      Map.new(@museums, fn {_category, %{world: world}} ->
        {world,
         start_zone(world_id: world, instance_id: 834_000 + System.unique_integer([:positive]))}
      end)

    failures =
      for %{quest: quest, objective: objective, pedestal: pedestal, museum: museum} <-
            donation_quests(),
          failure = use_pedestal(zones[museum.world], quest, objective, pedestal, museum),
          failure != nil,
          do: failure

    assert failures == []
  end

  defp use_pedestal(zone, quest, objective, pedestal, museum) do
    [receiver | _] = creatures_of(zone, museum.receiver, museum.at, 60.0)
    hand_in = receiver.entity.position

    case creatures_of(zone, pedestal, hand_in, @museum_radius) do
      [] ->
        elsewhere = for c <- creatures_of(zone, pedestal, hand_in, 5_000.0), do: c.entity.position

        "quest #{quest}: no pedestal #{pedestal} within #{@museum_radius} m of the hand-in #{inspect(hand_in)} " <>
          "in world #{museum.world} (it stands at #{inspect(elsewhere)})"

      [unit | _] ->
        {px, py, pz} = unit.entity.position
        id = 74_000 + System.unique_integer([:positive])
        MemoryStore.reset(id)

        guid =
          enter(zone, connection(),
            id: id,
            position: {px + 1.5, py, pz},
            character: [level: 50, faction_id: museum.faction],
            health: 10_000
          )

        collect_packets(100)
        {:ok, _} = Instance.quest_command(zone, guid, {:add, quest})
        Instance.activate_unit(zone, guid, unit.entity.guid, :cast, 1)

        done? = eventually(fn -> progress(id, quest) == [1] end, 4_000)
        left = progress(id, quest)
        Instance.leave(zone, guid)
        _ = Instance.info(zone)
        collect_packets(50)
        MemoryStore.reset(id)

        if done?,
          do: nil,
          else:
            "quest #{quest}: using pedestal #{pedestal} at #{inspect(unit.entity.position)} " <>
              "(#{Float.round(dist(unit.entity.position, hand_in), 1)} m from the hand-in) left objective " <>
              "#{objective} at #{inspect(left)}"
    end
  end
end
