defmodule BezgelorWorld.Zone.ExplorerPromptDoorsTest do
  @moduledoc """
  Player reports 1732 and 1967 (builds 65fc42def6 and bc293237b8, issue 922): the Explorer door entrance
  "Auroria - T2 - Explorer Door Entrance - m1344" (Creature2 26655, the Necrohive Entrance of Protostar
  Honeyworks, "Top Tier Taste" 5973) did nothing when used. The unit has no activate spell, only an
  activation prompt (localizedTextIdActivateSpellText 231087), as the Prosperity Caverns 'Tunnel' (45987)
  does, so the client presses it with ClientActivateUnit. The client's PathExplorerDoorEntrance row 58 pairs
  it with the inside unit 26672 and its surface marker (WorldLocation2 31587). The generator's
  `explorer_door` rule wrote no exit for a unit without an activate spell; it now writes units with a prompt
  too, and this test holds the server to both ends of that pair.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @world 22

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp unit(zone, creature_id, near) do
    assert [creature | _] = creatures_of(zone, creature_id, near, 30.0)
    creature.entity.guid
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp marker(id) do
    {:ok, l} = BezgelorData.Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp start(id, at) do
    zone = start_zone(world_id: @world, instance_id: 800_000 + System.unique_integer([:positive]))
    guid = enter(zone, connection(), id: id, position: at, character: [level: 20], health: 10_000)
    collect_packets(200)
    {zone, guid}
  end

  test "the Necrohive Entrance (26655, a prompt and no spell) takes a player in", %{id: id} do
    at = {-1316.0, -895.6, -2041.4}
    {zone, guid} = start(id, at)

    # ClientActivateUnit: the press a prompt unit gets (no activate spell, so no cast).
    Instance.activate_unit(zone, guid, unit(zone, 26_655, at), :plain, 0)

    assert_receive {:teleport_to, location}, 8_000
    assert location.world_id == @world
    assert distance(location.position, marker(31_963)) < 0.5
  end

  test "the inside unit of the Necrohive Explorer door (26672) takes the player back out",
       %{id: id} do
    at = {-1217.0, -1014.1, -2073.2}
    {zone, guid} = start(id, at)

    Instance.activate_unit(zone, guid, unit(zone, 26_672, at), :plain, 0)

    assert_receive {:teleport_to, location}, 8_000
    assert location.world_id == @world
    assert distance(location.position, marker(31_587)) < 0.5
  end
end
