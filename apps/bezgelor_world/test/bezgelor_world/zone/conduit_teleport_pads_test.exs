defmodule BezgelorWorld.Zone.ConduitTeleportPadsTest do
  @moduledoc """
  Report 2639 (1.2.2, "On Through the Light", 8598, Grimvault): the Eldan teleport platform into the Conduit did
  nothing.

  The two pads (Creature2 43098 "Phagelab Surface to Spire Teleport", no activate spell) stand in Facility Beta
  and Facility Gamma. "Use the Eldan teleport platform to enter the Conduit" (objective 15346, EnterArea) was
  credited on the pad, and nobody was moved. The Conduit (WorldZone 2956) has its two arrival markers beside its
  two outer rooms: its exit marker, WorldLocation2 40996 (Gamma's side), and 34947 (Beta's).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  # {side, the pad, its WorldLocation2 outside, the marker inside}
  @sides [
    {"Beta", {-651.032, -953.247, -4027.937}, 34_949, 34_947},
    {"Gamma", {-651.032, -953.247, -4164.019}, 40_998, 40_996}
  ]

  setup do
    id = 73_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp marker(id) do
    {:ok, l} = BezgelorData.Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  # The player walks from 10 m away onto the pad.
  defp walk_onto(id, {x, y, z} = pad) do
    start = {x + 10.0, y, z}
    zone = start_zone(world_id: 1061, instance_id: 840_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(),
        id: id,
        position: start,
        character: [level: 48],
        health: 1_000_000
      )

    collect_packets(200)

    for p <- [start, {x + 6.5, y, z}, {x + 1.0, y, z}, pad] do
      Instance.player_moved(zone, guid, p, nil)
      _ = Instance.info(zone)
    end
  end

  for {side, pad, outside, inside} <- @sides do
    test "the platform in Facility #{side} credits 8598 and takes the player into the Conduit", %{
      id: id
    } do
      MemoryStore.save_quest(id, %{id: 8598, state: 1, flags: 2, objectives: [0], reset: nil})

      walk_onto(id, unquote(Macro.escape(pad)))

      assert_receive {:teleport_to, location}, 8_000
      assert location.world_id == 1061
      assert distance(location.position, marker(unquote(inside))) < 0.5
      assert get_in(MemoryStore.dump(id), [:quests, 8598, :objectives]) == [1]
    end

    test "the platform inside the Conduit leads back to Facility #{side}", %{id: id} do
      walk_onto(id, marker(unquote(inside)))

      assert_receive {:teleport_to, location}, 8_000
      assert location.world_id == 1061
      assert distance(location.position, marker(unquote(outside))) < 3.0
    end
  end
end
