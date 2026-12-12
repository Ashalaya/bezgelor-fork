defmodule BezgelorWorld.Spell.CastEndOnTransferZoneTest do
  @moduledoc """
  A player moved out of a zone (a teleport into a dungeon, an instance entry) ends its casts.

  Production report 1551: a Medic accepted a dungeon queue while casting Discharge, was
  teleported, and its cast animation kept looping. `Instance.transfer_out/2` removed the player
  and its caster without a word: the client's spell object only ends on ServerSpellFinish or
  ServerSpellInterrupted1 (or the caster's removal, which a teleport does not send), so the
  player's own client kept the cast, and the viewers in the old zone kept it too. Now the
  leaving player's casts are ended first, as a cast the caster moved out of is: the caster and
  the other players get ServerSpellInterrupted1 with CastResult CasterMovement (0x22).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerSpellInterrupted1
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @near {1004.0, 10.0, 1000.0}
  # Discharge (38201) is cast as its pulse (58832), which is what is pending while it runs.
  @discharge 38_201
  @pulse 58_832

  @moduletag timeout: 120_000

  setup do
    {zone, _world_id} = start_zone(976_000)
    {:ok, zone: zone}
  end

  defp collect_all(ms) do
    deadline = System.monotonic_time(:millisecond) + ms
    collect_all_loop(deadline, [])
  end

  defp collect_all_loop(deadline, acc) do
    left = max(deadline - System.monotonic_time(:millisecond), 0)

    receive do
      {:sent, who, opcode, data} -> collect_all_loop(deadline, [{who, opcode, data} | acc])
    after
      left -> Enum.reverse(acc)
    end
  end

  defp cast_id(data), do: data |> PacketReader.new() |> PacketReader.read_uint32() |> elem(1)

  defp sent(packets, who, opcode, id),
    do: for({^who, ^opcode, data} <- packets, cast_id(data) == id, do: data)

  defp encode(struct) do
    {:ok, w} = ServerSpellInterrupted1.write(struct, PacketWriter.new())
    PacketWriter.to_binary(w)
  end

  defp pending_pulse(zone, guid) do
    {id, _cast} =
      Enum.find(zone_state(zone).player_info[guid].caster.pending, fn {_id, cast} ->
        cast.spell4.id == @pulse
      end)

    id
  end

  test "a player moved out of the zone mid-cast: its cast ends for itself and for the viewer",
       ctx do
    caster = enter_player(ctx.zone, 31, class: 4, position: @pos, health: 100_000)
    _viewer = enter_player(ctx.zone, 32, class: 1, position: @near, health: 100_000)
    flush_sent()

    cast(ctx.zone, caster, @discharge, caster, 1)
    id = pending_pulse(ctx.zone, caster)

    assert {:ok, _entity, _cooldowns} = Instance.transfer_out(ctx.zone, caster)

    packets = collect_all(500)

    ended = encode(%ServerSpellInterrupted1{server_unique_id: id, cast_result: 0x22})

    viewer =
      encode(%ServerSpellInterrupted1{
        server_unique_id: id,
        cast_result: 0x22,
        caster_unit_id: caster
      })

    assert sent(packets, 31, :server_spell_interrupted1, id) == [ended]
    assert sent(packets, 32, :server_spell_interrupted1, id) == [viewer]
  end
end
