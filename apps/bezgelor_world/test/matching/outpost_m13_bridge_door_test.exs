defmodule BezgelorWorld.Matching.OutpostM13BridgeDoorTest do
  @moduledoc """
  Reports 1575 (1.1.3) and 1810 (1.1.4): in Outpost M-13 (world 1319), "inside the Steady Traveler's Bridge, you
  can't move on because the door doesn't open"; "the main door doesn't open to start the instance". Production
  since 12-01: 46 runs of the expedition, none finished (27 reset after the group left, the rest closed).

  The bridge's way out is a door of the client's own map: Map/ShiphandAsteroidMining places PRP_Shiphand_Door_000.m3
  as prop 1057013 at (9782.28, -929.38, 5224.59), 7 m from where report 1575 was filed and between the start
  (WorldLocation2 16970) and the cargo hold the second objective sends the group to (1442, WorldLocation2 33115,
  radius 150 m: the doorway is 151.6 m from its centre). The client keeps a door prop shut until a door unit bound
  to it (ActivePropId) says open, as for Fragment Zero's iris doors.

  The mission's own door, Creature2 23591 "Shiphand Door - W1319 - Shiphand Asteroid Mining - Door" (display 24764),
  carries `prerequisiteIdAnimState` 4106 ("level < 1", never true), and the client plays a unit's animation state
  only while that condition holds: it kept the door drawn shut however open the server sent it (issue #965).
  Creature2 22494 "Shiphand Door - W1232 - Shiphand Infestation - Door" is the same model (display 24764, faction
  219) with no animation prerequisite, and stands in, as on Rage Logic (tools/research/expedition_door_props.py).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Scripts.OutpostM13

  @door 22_494
  @mission_door 23_591
  @prop 1_057_013
  @prop_at {9782.28, -929.38, 5224.59}
  @milo 41_201
  @milo_at {9791.18, -932.67, 5264.28}

  defp m13 do
    start_zone(
      world_id: 1319,
      instance_id: 880_000 + System.unique_integer([:positive]),
      instance: %{kind: :expedition, owner: {:solo, 1}},
      scripts: [{:map, :all, OutpostM13, nil}, {:public_event, [108], OutpostM13.Event, nil}]
    )
  end

  test "reports 1575, 1810: the bridge door stands on its map prop, a door, open" do
    zone = m13()
    assert [door] = creatures_of(zone, @door, @prop_at, 1.0)
    create = ServerEntityCreate.from_creature(door)
    assert create.active_prop_id == @prop
    assert create.entity_type == 4
    assert {12, 2, 4} in create.stats, "the door is not open: #{inspect(create.stats)}"

    # issue #965: the stand-in, not the mission's own 23591, whose animation prerequisite 4106 never holds.
    assert creatures_of(zone, @mission_door, @prop_at, 1.0) == []
  end

  test "control: Captain Milo and the bridge crew still stand where they did" do
    zone = m13()
    assert [_milo] = creatures_of(zone, @milo, @milo_at, 1.0)

    for crew <- [29_428, 29_432] do
      assert [_] = creatures_of(zone, crew, @milo_at, 15.0)
    end
  end
end
