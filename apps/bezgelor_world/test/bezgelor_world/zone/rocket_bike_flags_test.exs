defmodule BezgelorWorld.Zone.RocketBikeFlagsTest do
  @moduledoc """
  Storm the Gates (4670): the Mark IX Rocket Bike (Creature2 17195) has a row tied to the quest's first objective
  (uiFlags 0xAF, questAnimStateId 4670, questAnimObjectiveIndex 0), which the client's mouse pick skips once that
  objective is done (the 1.2.4 test, T2-Q-STORM-BIKE). It is sent with ServerUnitFlags, its own uiFlags less 0x80.
  """
  use ExUnit.Case, async: false

  import Bitwise

  alias BezgelorWorld.Zone.{Creatures, InstanceHooks}

  test "in world 51 the Mark IX Rocket Bike (17195) comes with UI flags the client can pick it with (no 0x80)" do
    {_count, zone} =
      InstanceHooks.load_spawns(%{zone_id: 51, zone_data: %{}, zone_creatures: Creatures.new(51)})

    bike = Enum.find(Map.values(zone.creatures), &(&1.entity.creature_id == 17_195))
    assert bike, "no Mark IX Rocket Bike is spawned in world 51"

    {:ok, row} = BezgelorData.Store.get_creature_full(17_195)
    assert (row.uiFlags &&& 0x80) != 0

    packets = BezgelorProtocol.CreatureView.packets_for(bike)

    assert {:server_unit_flags, bin} = List.keyfind(packets, :server_unit_flags, 0),
           "no ServerUnitFlags for the bike"

    <<guid::little-32, flags::little-32, ui_flags::little-32>> = bin
    assert guid == bike.entity.guid
    assert flags == row.flags
    assert (ui_flags &&& 0x80) == 0
    assert ui_flags == (row.uiFlags &&& bnot(0x80))
  end
end
