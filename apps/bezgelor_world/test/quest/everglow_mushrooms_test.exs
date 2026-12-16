defmodule BezgelorWorld.Quest.EverglowMushroomsTest do
  @moduledoc """
  "Everglow Mushrooms" (Exile 6221, objective 9871; Dominion 6573, objective 10228), Wilderrun Chase,
  Wilderrun. Issue 1069 (reports 1579, 1869): after the quest is accepted, the mushrooms to collect do
  not appear.

  The quest giver is an Everglow Mushroom (Creature2 28716, `questIdGiven` 6221 and 6573). The step is a
  VirtualCollect (32) of virtual item 104 "Everglow Mushroom", count 6, TargetGroup (reward pane) 6669 =
  Creature2 28717 "Everglow Mushroom - Q6221", a CollectableUnit with the activate spell 1817 and
  `prerequisiteIdAnimState` 10819 (IsObjectiveActive 6221 objective 0, or 6573 objective 0). The capture
  has 24 of them in Wilderrun Chase (`creature_spawns.json`, world 22, `object_spawns`), in the two
  circles of the step's map markers (WorldLocation2 22148 and 22149).

  The server's whole path holds, on the build of the reports (1.1.4) as on this one: the zone spawns
  the mushrooms, sends them to a player in view as CollectableUnits, hides none of them from a player
  on the quest, and a use advances the step.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules, Relations}

  @mushroom 28_717
  @wilderrun 22
  @chase {1610.0, -794.0, -2567.0}

  defp objective(quest_id, objective_id) do
    {:ok, info} = Info.get(quest_id)
    Enum.find(info.objectives, &(&1.id == objective_id))
  end

  test "using an Everglow Mushroom counts for both quests' step" do
    for {quest, objective} <- [{6221, 9871}, {6573, 10228}] do
      assert ObjectiveRules.matches?(
               objective(quest, objective),
               {:activate, @mushroom},
               Relations.target_groups(@mushroom)
             ),
             "#{quest}: #{objective}"
    end
  end

  describe "in Wilderrun Chase" do
    setup do
      id = 106_900 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      zone =
        start_zone(
          world_id: @wilderrun,
          instance_id: 869_000 + System.unique_integer([:positive])
        )

      {:ok, id: id, zone: zone}
    end

    for {quest, faction} <- [{6221, 167}, {6573, 166}] do
      test "a player on #{quest} sees the mushrooms and collects one", %{id: id, zone: zone} do
        quest = unquote(quest)

        mushrooms =
          zone
          |> Instance.creatures_in_range(@chase, 400.0)
          |> Enum.filter(&(&1.entity.creature_id == @mushroom))

        assert length(mushrooms) >= 6, "#{length(mushrooms)} Everglow Mushrooms in the zone"

        [mushroom | _] =
          Enum.sort_by(mushrooms, fn %{entity: %{position: {x, _, z}}} ->
            {cx, _, cz} = @chase
            (x - cx) ** 2 + (z - cz) ** 2
          end)

        guid =
          enter(zone, connection(),
            id: id,
            position: mushroom.entity.position,
            character: [level: 35, faction_id: unquote(faction)]
          )

        # The mushrooms in view are sent to the client as CollectableUnits (entity type 8), as the
        # view sends them on entering the world.
        {world_id, instance_id} = zone

        {packets, _} =
          BezgelorProtocol.CreatureView.enter_world(
            %{entity_guid: guid, instance_id: instance_id},
            world_id,
            mushroom.entity.position
          )

        sent =
          for {:server_entity_create, bin} <- packets,
              do: BezgelorWorld.Test.SpellPacketDecode.entity_create(bin)

        assert Enum.any?(sent, &(&1.creature_id == @mushroom and &1.entity_type == 8)),
               "no Everglow Mushroom sent: #{inspect(Enum.frequencies_by(sent, & &1.creature_id))}"

        {:ok, _} = Instance.quest_command(zone, guid, {:add, quest})
        assert eventually(fn -> state(id, quest) == 1 end, 3_000)

        hidden = Instance.hidden_units(zone, guid)
        refute Enum.any?(mushrooms, &MapSet.member?(hidden, &1.entity.guid))

        Instance.activate_unit(zone, guid, mushroom.entity.guid, :cast, 1)

        assert eventually(fn -> progress(id, quest) > 0 end, 6_000),
               "no progress: #{inspect(MemoryStore.dump(id).quests[quest])}"
      end
    end
  end

  defp state(id, quest), do: (MemoryStore.dump(id) |> get_in([:quests, quest]) || %{})[:state]

  defp progress(id, quest) do
    case (MemoryStore.dump(id) |> get_in([:quests, quest]) || %{})[:objectives] do
      [n | _] when is_integer(n) -> n
      _ -> 0
    end
  end
end
