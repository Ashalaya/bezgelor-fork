defmodule BezgelorWorld.Scripts.DeraduneRockDoorsTest do
  @moduledoc """
  The Rock Doors of Deradune (Creature2 10772, GitHub #1712): nothing opened them, so the entrance of Witchrock
  Passage stayed shut and the race challenge inside could not be started. Now the doors stand shut on their map
  props and the switch beside a door opens it (`BezgelorWorld.Scripts.DeraduneRockDoors`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.DeraduneRockDoors

  @door 10_772
  @inner_switch 10_843
  @entrance 10_844
  @witchrock_door {-5690.896, -910.5026, -1518.662}
  @far_door {-6007.641, -1005.284, -1497.713}
  @inner_switch_at {-5704.87, -907.6249, -1521.969}
  @outside {-5680.0, -909.0, -1517.0}

  defp open?(zone, door), do: Instance.get_creature(zone, door)[:door_open] == true

  defp unit(zone, creature_id, at) do
    assert [%{entity: %{guid: guid}}] = creatures_of(zone, creature_id, at, 1.0)
    guid
  end

  test "the entrance switches stand outside their doors, and the script is Deradune's" do
    for {{x, _, z} = at, _yaw} <- DeraduneRockDoors.entrances() do
      {dx, _, dz} =
        Enum.min_by([@witchrock_door, @far_door], &BezgelorWorld.Script.Context.distance(&1, at))

      assert_in_delta :math.sqrt((x - dx) * (x - dx) + (z - dz) * (z - dz)), 6.6, 0.05
    end

    assert {DeraduneRockDoors, nil} in BezgelorWorld.Script.Registry.lookup(:map, 22)
  end

  test "at Witchrock Passage: the door stands shut; either switch opens that door, not the far one" do
    id = 71_200 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 22,
        instance_id: 871_200 + System.unique_integer([:positive]),
        scripts: [{:map, :all, DeraduneRockDoors, nil}]
      )

    guid =
      enter(zone, connection(),
        id: id,
        position: @outside,
        character: [level: 10, active_path: 3]
      )

    collect_packets(200)

    door = unit(zone, @door, @witchrock_door)
    far = unit(zone, @door, @far_door)
    assert Instance.get_creature(zone, door).spawn_def[:active_prop_id] == 245_266
    refute open?(zone, door)

    {entrance_at, _} = hd(DeraduneRockDoors.entrances())
    Instance.activate_unit(zone, guid, unit(zone, @entrance, entrance_at), :plain)
    assert eventually(fn -> open?(zone, door) end, 5_000)
    refute open?(zone, far)

    # From the inside too (the switch the capture has).
    Instance.activate_unit(zone, guid, unit(zone, @inner_switch, @inner_switch_at))
    Process.sleep(500)
    assert open?(zone, door)
  end
end
