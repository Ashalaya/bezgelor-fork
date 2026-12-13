defmodule BezgelorWorld.Shiphand.InfestationDoorsTest do
  @moduledoc """
  Issue 1240: in Infestation (world 1232) "a door does not open and the run cannot continue"; the door out of the
  first room. Reports 1746 and 2200 were filed at (-0.3, -500.0, 87.5) and (0.0, -500.0, 71.8) on the Blue Sparrow,
  by WorldLocation2 33174, the anchor of objective 1005 "Proceed onto the cargo ship".

  Map/ShiphandInfestation places three PRP_Shiphand_Door_000 props, each on the way the event takes: 1070889 at
  (0.01, -497.2, 100.75), 13 m past 33174, between the Blue Sparrow and the X-82's hull breaches; 2209465 at
  (-72.39, -512.68, 139.18), beside the Medical Supplies, between them and the cargo bay; 1070904 at
  (-34.13, -522.84, 86.57), between the medical supplies and the Medical Bay. The client keeps a door prop shut
  until a door unit bound to it (ActivePropId) says open, and the instance spawned none. Creature2 22494 "Shiphand
  Door - W1232 - Shiphand Infestation - Door" (CreationTypeEnum 4, display 24764) is the mission's door.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Scripts.Infestation

  @door 22_494
  @doors [
    {1_070_889, {0.01, -497.2, 100.75}},
    {2_209_465, {-72.39, -512.68, 139.18}},
    {1_070_904, {-34.13, -522.84, 86.57}}
  ]

  defp infestation do
    start_zone(
      world_id: 1232,
      instance_id: 890_000 + System.unique_integer([:positive]),
      instance: %{kind: :expedition, owner: {:solo, 1}},
      scripts: [{:map, :all, Infestation, nil}, {:public_event, [95], Infestation.Event, nil}]
    )
  end

  test "issue 1240: each door of the map stands bound to its prop, a door, open from the start" do
    zone = infestation()

    for {prop, at} <- @doors do
      assert [door] = creatures_of(zone, @door, at, 1.0), "no door on prop #{prop}"
      create = ServerEntityCreate.from_creature(door)
      assert create.active_prop_id == prop
      assert create.entity_type == 4

      assert {12, 2, 4} in create.stats,
             "the door on #{prop} is not open: #{inspect(create.stats)}"
    end
  end

  test "control: the Blue Sparrow's vents still stand where they did" do
    zone = infestation()
    assert length(creatures_of(zone, 22_493, {0.0, -500.0, 50.0}, 60.0)) == 3
  end
end
