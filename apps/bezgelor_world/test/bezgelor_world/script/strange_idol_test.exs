defmodule BezgelorWorld.StrangeIdolTest do
  @moduledoc """
  Strange Idol (5323, Galeras, GitHub #2148): "Survive an ambush by the Stormwing Falkrin at the Windy Hollow"
  (8098, CompleteEvent of event 139, which PublicEvent.tbl does not have). The marker no longer does the step; a
  holder who comes to the idol is ambushed (`Scripts.StrangeIdol`), and the step is done when the ambush falls.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Scripts.StrangeIdol
  alias BezgelorWorld.Zone.Instance

  @quest 5323
  @site {5817.6, -902.8, -2947.7}
  @ambush [14_609, 14_613]

  test "reaching the idol's marker no longer does the step" do
    {:ok, info} = Info.get(@quest)
    [objective] = info.objectives
    assert objective.id == 8098 and objective.type == 25 and objective.data == 139
    refute ObjectiveRules.event_stand_in?(objective)
    refute ObjectiveRules.location_objective?(objective)
  end

  describe "at the idol" do
    setup do
      MemoryStore.reset(7701)
      on_exit(fn -> MemoryStore.reset(7701) end)
      MemoryStore.save_quest(7701, %{id: @quest, state: 1, flags: 0, objectives: [0], reset: nil})
      {:ok, zone: start_zone(scripts: [{:map, :all, StrangeIdol, nil}])}
    end

    test "a holder is ambushed, and the step is done when the ambush falls", %{zone: zone} do
      player = enter(zone, connection(), position: @site, character: %{level: 20}, health: 1_000_000)

      assert eventually(fn -> length(ambush(zone)) == 3 end, 5_000), "no ambush: #{inspect(script_errors(zone))}"
      assert Enum.sort(Enum.uniq(Enum.map(ambush(zone), & &1.entity.creature_id))) == @ambush
      refute_packet(:server_quest_objective_update, 100)

      for c <- ambush(zone), do: damage(zone, c.entity.guid, player, c.entity.health + 10)

      {:ok, data} = await_objective_update()
      {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
      {:ok, index, _} = PacketReader.read_uint32(r)
      assert {quest_id, index} == {@quest, 0}
    end

    test "nothing comes for a player away from the idol", %{zone: zone} do
      {x, y, z} = @site
      enter(zone, connection(), position: {x + 60.0, y, z}, character: %{level: 20})
      Process.sleep(2_500)
      assert ambush(zone) == []
    end
  end

  defp ambush(zone) do
    Instance.creatures_in_range(zone, @site, 30.0, true)
    |> Enum.filter(&(&1.entity.creature_id in @ambush and &1.entity.health > 0))
  end

  defp await_objective_update do
    receive do
      {:sent, :server_quest_objective_update, data, _} -> {:ok, data}
      {:sent, _, _, _} -> await_objective_update()
    after
      3_000 -> :timeout
    end
  end
end
