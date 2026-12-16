defmodule BezgelorWorld.BuzzbingOnslaughtTest do
  @moduledoc """
  Buzzbing Onslaught (5980, Auroria, GitHub #2160): "Defend the honey supplies from Buzzbings" (9054, CompleteEvent
  of event 209, "Complete the Arena" of another world). The marker no longer does the step: after the barrel, two
  waves of the quest's Honeyhive Ransackers come (`Scripts.BuzzbingOnslaught`), and the step is done when the second
  falls.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Scripts.BuzzbingOnslaught
  alias BezgelorWorld.Zone.Instance

  @quest 5980
  @site {-1372.181, -893.542, -2309.808}
  @ransackers [26_746, 26_757]

  test "reaching the marker no longer does the defence" do
    {:ok, info} = Info.get(@quest)
    defence = Enum.at(info.objectives, 2)
    assert defence.id == 9054 and defence.type == 25 and defence.data == 209
    refute ObjectiveRules.event_stand_in?(defence)
  end

  describe "at the honey barrel" do
    setup do
      MemoryStore.reset(7701)
      on_exit(fn -> MemoryStore.reset(7701) end)
      {:ok, zone: start_zone(scripts: [{:map, :all, BuzzbingOnslaught, nil}])}
    end

    defp hold(objectives),
      do: MemoryStore.save_quest(7701, %{id: @quest, state: 1, flags: 0, objectives: objectives, reset: nil})

    test "two waves come after the barrel, and the step is done when the second falls", %{zone: zone} do
      hold([1, 1, 0])
      player = enter(zone, connection(), position: @site, character: %{level: 17}, health: 1_000_000)

      for _wave <- 1..2 do
        assert eventually(fn -> length(alive(zone)) == 3 end, 5_000), "no wave: #{inspect(script_errors(zone))}"
        assert Enum.sort(Enum.uniq(Enum.map(alive(zone), & &1.entity.creature_id))) == @ransackers
        for c <- alive(zone), do: damage(zone, c.entity.guid, player, c.entity.health + 10)
      end

      {:ok, data} = await_objective_update()
      {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
      {:ok, index, _} = PacketReader.read_uint32(r)
      assert {quest_id, index} == {@quest, 2}
    end

    test "nothing comes before the barrel is used", %{zone: zone} do
      hold([1, 0, 0])
      enter(zone, connection(), position: @site, character: %{level: 17})
      Process.sleep(2_500)
      assert alive(zone) == []
    end
  end

  defp alive(zone) do
    Instance.creatures_in_range(zone, @site, 30.0, true)
    |> Enum.filter(&(&1.entity.creature_id in @ransackers and &1.entity.health > 0))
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
