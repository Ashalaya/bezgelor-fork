defmodule BezgelorWorld.E2E.Portal2530SessionTest do
  @moduledoc """
  The two open-world doors of the instances of levels 25 to 30, walked over the wire from Galeras (world 51):

    * "Transport to the Positron" (creature 32244, InstancePortal 24, levels 26 to 32, type 1: no game mode
      dialog) takes a character into Rage Logic (world 1627) from level 25, the level the unit's own prerequisite
      (19337) and the quest that leads to it (6836) name (report 2759); a level 24 character gets the wrong-level
      error and stays;
    * the Simulation Entrance (creature 51593, InstancePortal 89, level 30 and up, type 0: the game mode dialog,
      answered with ClientSetInstanceSettings) takes a level 30 character into the Siege of Tempest Refuge
      (world 1233); a level 29 character is refused.

  The character clicks the door (ClientEntityInteract, InteractionType InstancePortal) beside it; every packet it
  receives (apart from the creature flood) is checked by the client's parser.
  """
  use BezgelorDb.DataCase

  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.{GroupRun, Instances, TestClient}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 400_000

  @rage_door {32_244, {3579.52, -944.84, 647.99}}
  @siege_door {51_593, {2700.91, -1226.03, 928.47}}

  setup_all do
    {:ok, _} =
      BezgelorProtocol.TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_portal_2530_listener
      )

    on_exit(fn -> BezgelorProtocol.TcpListener.stop(:e2e_portal_2530_listener) end)
    {:ok, port: BezgelorProtocol.TcpListener.get_port(:e2e_portal_2530_listener)}
  end

  setup do
    on_exit(fn -> for i <- Instances.list(), do: Instances.force_reset(i.key) end)
    :ok
  end

  # A character in Galeras, two metres from the door.
  defp beside(prefix, level, {_creature, {x, y, z}}),
    do: GroupRun.player(prefix, 1, 1, level, 167, at: {51, 1000, {x + 2.0, y, z}})

  defp click(client, {creature_id, {x, y, z}}) do
    door =
      Enum.find_value(1..50, fn _ ->
        found =
          {51, 1}
          |> Instance.creatures_in_range({x, y, z}, 30.0, false)
          |> Enum.find(&(&1.entity.creature_id == creature_id))

        found || (Process.sleep(100) && nil)
      end)

    assert door, "door #{creature_id} is not standing in Galeras"

    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(door.entity.guid)
      |> PacketWriter.write_bits(Instances.interaction_type(), 7)
      |> PacketWriter.to_binary()

    {TestClient.send_packet(client, :client_entity_interact, payload), door.entity.guid}
  end

  defp settings(guid) do
    PacketWriter.new()
    |> PacketWriter.write_bits(guid, 32)
    |> PacketWriter.write_bits(0, 2)
    |> PacketWriter.write_bits(0, 8)
    |> PacketWriter.write_bits(0, 11)
    |> PacketWriter.flush_bits()
    |> PacketWriter.to_binary()
  end

  # Report 2759: a level 25 player of "Expedition: Help Request" (6836, offered from level 25) was refused.
  for {level, name} <- [{25, "Rageedge"}, {27, "Rageport"}] do
    test "Transport to the Positron: level #{level} clicks the door and arrives in Rage Logic (type 1: no game mode dialog)",
         ctx do
      client = GroupRun.enter(ctx.port, beside(unquote(name), unquote(level), @rage_door))
      {client, _guid} = click(client, @rage_door)
      {client, world} = GroupRun.change_world(client)
      assert world == 1627
      {client, _} = TestClient.expect(client, :server_instance_settings)
      client = GroupRun.loaded(client)
      assert Enum.any?(Instances.list(), &(&1.world_id == 1627))
      TestClient.close(client)
    end
  end

  test "Transport to the Positron: a level 24 character is refused (the unit needs 25)",
       ctx do
    client = GroupRun.enter(ctx.port, beside("Ragelow", 24, @rage_door))
    {client, _guid} = click(client, @rage_door)
    {client, error} = TestClient.expect(client, :server_generic_error, 15_000)
    assert <<code, _::binary>> = error
    assert code == Instances.error_code(:wrong_level)
    {client, packets} = TestClient.collect(client, 500)

    refute Enum.any?(packets, fn {op, _} ->
             op in [:server_show_instance_game_mode_dialog, :server_change_world]
           end)

    refute Enum.any?(Instances.list(), &(&1.world_id == 1627))
    TestClient.close(client)
  end

  test "the Simulation Entrance: level 30 clicks the door, answers the game mode dialog and arrives in the Siege of Tempest Refuge",
       ctx do
    client = GroupRun.enter(ctx.port, beside("Siegeport", 30, @siege_door))
    {client, guid} = click(client, @siege_door)
    {client, _dialog} = TestClient.expect(client, :server_show_instance_game_mode_dialog, 15_000)
    client = TestClient.send_packet(client, :client_set_instance_settings, settings(guid))
    {client, world} = GroupRun.change_world(client)
    assert world == 1233
    {client, _} = TestClient.expect(client, :server_instance_settings)
    client = GroupRun.loaded(client)
    assert Enum.any?(Instances.list(), &(&1.world_id == 1233))
    TestClient.close(client)
  end

  test "the Simulation Entrance: a level 29 character is refused (InstancePortal 89 needs 30)",
       ctx do
    client = GroupRun.enter(ctx.port, beside("Siegelow", 29, @siege_door))
    {client, _guid} = click(client, @siege_door)
    {client, error} = TestClient.expect(client, :server_generic_error, 15_000)
    assert <<code, _::binary>> = error
    assert code == Instances.error_code(:wrong_level)
    {client, packets} = TestClient.collect(client, 500)
    refute Enum.any?(packets, fn {op, _} -> op == :server_change_world end)
    refute Enum.any?(Instances.list(), &(&1.world_id == 1233))
    TestClient.close(client)
  end
end
