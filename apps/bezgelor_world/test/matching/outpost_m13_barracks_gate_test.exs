defmodule BezgelorWorld.Matching.OutpostM13BarracksGateTest do
  @moduledoc """
  Outpost M-13's barracks gate on the surface, the way to the mine. Map/ShiphandAsteroidMining places
  PRP_Shiphand_Door_000.m3 as area prop 2502137 at (-332.26, -503.97, 156.84); Creature2 41224 "W1319 - Barracks
  Door (Controller Unit)" (a door, the bridge door's model) is bound to it and keeps it shut. Retail (a community
  tester): the Door Controls beside it (Creature2 41221, measured in the client at -335.29 -503.54 152.06, set 2 m higher and half a metre south-west on the wall) can be
  used once the ten datachrons are in and "search the mine" (1439) is open, and they open the gate. Here the
  Door Controls come with phase 8 ("active:1439") and `Scripts.OutpostM13` opens the gate when they are used.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Scripts.{Expedition, OutpostM13}

  @gate 41_224
  @prop 2_502_137
  @prop_at {-332.26, -503.97, 156.84}
  @controls 41_221
  @controls_at {-335.64, -501.54, 152.41}

  defp m13 do
    start_zone(
      world_id: 1319,
      instance_id: 890_000 + System.unique_integer([:positive]),
      instance: %{kind: :expedition, owner: {:solo, 1}},
      scripts: [{:map, :all, OutpostM13, nil}, {:public_event, [108], OutpostM13.Event, nil}]
    )
  end

  defp fire(zone, hook, args) do
    %{id: id} = Enum.find(script_list(zone), &(&1.module == OutpostM13))
    Instance.scripts(zone, {:trigger, id, hook, args})
  end

  defp open?(gate), do: {12, 2, 4} in ServerEntityCreate.from_creature(gate).stats

  test "the gate stands shut on its map prop from the start" do
    zone = m13()
    assert [gate] = creatures_of(zone, @gate, @prop_at, 1.0)
    create = ServerEntityCreate.from_creature(gate)
    assert create.active_prop_id == @prop
    assert create.entity_type == 4
    refute open?(gate)
  end

  test "the Door Controls come when \"search the mine\" opens (phase 8), not before" do
    definition = BezgelorWorld.PublicEvent.Definitions.get(108)
    assert %{phase: 8, on: {:active, 1439}} in definition.phase_on

    # (on the wall at the height it was seen in the client: kept there, not set down on the floor)
    assert [{:spawn, @controls, @controls_at, %{keep_height: true}}] =
             for(a <- Expedition.phase_actions(1319, 8), match?({:spawn, @controls, _, _}, a), do: a)

    refute Enum.any?(for(p <- 0..7, a <- Expedition.phase_actions(1319, p), do: a), &match?({:spawn, @controls, _, _}, &1))
  end

  test "using the Door Controls opens the gate" do
    zone = m13()
    _player = enter(zone, connection(), position: @controls_at, id: 7_901, health: 100_000_000)
    player = %{guid: player_guid(7_901)}
    controls = %{creature_id: @controls, guid: 900_101, position: @controls_at}

    :ok = fire(zone, :on_activate, [player, controls, :activate])

    assert eventually(
             fn ->
               case creatures_of(zone, @gate, @prop_at, 1.0) do
                 [gate] -> open?(gate)
                 _ -> false
               end
             end,
             5_000
           )
  end
end
