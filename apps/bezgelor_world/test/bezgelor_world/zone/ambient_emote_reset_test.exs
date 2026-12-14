defmodule BezgelorWorld.Zone.AmbientEmoteResetTest do
  @moduledoc """
  An ambient emote ends: the creature goes back to its idle stand state.

  Every Emotes row an ambient emote uses but one changes the stand state (`ChangesStandState`, StandState 7), and the
  client holds that pose, looping its animation and sound, until the unit's stand state changes again (WildStar64
  0x1404739b0 calls 0x14045bf30, which stores the state and the emote id on the unit). A creature that played one and
  was never put back stood in it for good, which sounded like an alarm. Lowland Hatchlings (Creature2 33435) in the
  Auroria world (22), near the Bio-Mech Facility, are the case a player reported.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.Packets.World.ServerEntityStandState
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Zone.{Creatures, Instance, InstanceSupervisor}

  @world 22
  @hatchling 33_435
  @watcher EntityId.player(74)
  @character %{id: 74, name: "Watcher", race: 1, sex: 0, class: 1, level: 50, faction_id: 166}

  setup do
    {:ok, _pid} = InstanceSupervisor.start_instance(@world, 1, %{id: @world, name: "Auroria"})
    on_exit(fn -> InstanceSupervisor.stop_instance(@world, 1) end)
    {:ok, zone: {@world, 1}}
  end

  test "a Hatchling that played an ambient emote is put back to its idle stand state", %{
    zone: zone
  } do
    bird =
      zone
      |> wait_for_creatures()
      |> Creatures.list()
      |> Enum.find(&(&1.entity.creature_id == @hatchling))

    guid = bird.entity.guid
    {x, y, z} = bird.entity.position
    conn = enter(zone, {x + 6.0, y, z}, self())
    BezgelorWorld.CreatureViewers.add(guid, conn)

    # The first emote comes within one gap (19.5 s) of the creature's first idle tick.
    assert_receive {:sent, :server_emote, <<_::binary>>}, 45_000

    idle =
      packet(%ServerEntityStandState{
        unit_id: guid,
        stand_state: ServerEntityStandState.state0(),
        emote_id: 0
      })

    assert_receive {:sent, :server_entity_stand_state, ^idle}, 10_000
  end

  defp packet(%ServerEntityStandState{} = p) do
    {:ok, writer} = ServerEntityStandState.write(p, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  defp enter(zone, position, test) do
    conn =
      spawn_link(fn ->
        loop = fn loop ->
          receive do
            {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
            _ -> :ok
          end

          loop.(loop)
        end

        loop.(loop)
      end)

    player = %Entity{
      guid: @watcher,
      type: :player,
      name: "Watcher",
      level: 50,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 10_000,
      max_health: 10_000
    }

    :ok = Instance.enter(zone, player, @character, conn)
    conn
  end

  defp creatures({world, instance}),
    do: :sys.get_state(Instance.via_tuple(world, instance), 60_000).zone_creatures

  defp wait_for_creatures(zone, tries \\ 600) do
    creatures = creatures(zone)

    cond do
      Enum.any?(Creatures.list(creatures), &(&1.entity.creature_id == @hatchling)) ->
        creatures

      tries == 0 ->
        flunk("the zone never spawned a Lowland Hatchling")

      true ->
        Process.sleep(100)
        wait_for_creatures(zone, tries - 1)
    end
  end
end
