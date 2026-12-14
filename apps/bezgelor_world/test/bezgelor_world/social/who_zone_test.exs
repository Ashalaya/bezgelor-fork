defmodule BezgelorWorld.Social.WhoZoneTest do
  @moduledoc """
  /who by zone, through the handler, with players standing in subzones.

  The client's /who names a zone by a top-level WorldZone (its zone lookup only
  considers rows without a parent zone), while a player's presence holds the
  subzone they stand in. Celestion (248) contains Western Celestion (1557),
  Celestion (1568), Celestial Falls (2043), Celestial River (1571) and the
  Celestial Falls under it (1572); Hycrest Interrogation Center (1363) is in
  Auroria (36).
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.SocialCase

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorWorld.Handler.SocialHandler, as: H

  @moduletag :database

  @celestion 248

  setup do
    start_db()
    falls = create_character("Falls")
    river = create_character("River")
    auroria = create_character("Auroria")
    login(falls, :falls, %{world_zone_id: 2043})
    login(river, :river, %{world_zone_id: 1572})
    login(auroria, :auroria, %{world_zone_id: 1363})
    {:ok, falls: falls, river: river, auroria: auroria}
  end

  defp state(character), do: %{session_data: %{character: character, entity_guid: 1}}

  defp request(parameters) do
    w = PacketWriter.write_uint32(PacketWriter.new(), length(parameters))
    w = Enum.reduce(parameters, w, & &1.(&2))
    w |> PacketWriter.write_uint32(0) |> PacketWriter.to_binary()
  end

  defp who(character, parameters) do
    assert {:reply_multi_world_encrypted, [{:server_who_response, answer}], _} =
             H.WhoRequest.handle(request(parameters), state(character))

    r = PacketReader.new(answer)
    {:ok, count, r} = PacketReader.read_uint32(r)

    {names, _} =
      Enum.map_reduce(1..count//1, r, fn _, r ->
        {:ok, name, r} = PacketReader.read_wide_string(r)
        {:ok, _realm, r} = PacketReader.read_wide_string(r)
        {:ok, _level, r} = PacketReader.read_uint32(r)

        {:ok, _race_class_sex_faction_path_zone, r} =
          PacketReader.read_bits(r, 5 + 5 + 2 + 14 + 3 + 15)

        {name, r}
      end)

    names
  end

  test "/who with no parameters lists the players of the asker's whole zone", ctx do
    names = who(ctx.falls, [])
    assert ctx.falls.name in names
    assert ctx.river.name in names
    refute ctx.auroria.name in names
  end

  test "a zone parameter matches the players in its subzones", ctx do
    zone = fn w ->
      w |> PacketWriter.write_bits(4, 4) |> PacketWriter.write_bits(@celestion, 15)
    end

    names = who(ctx.auroria, [zone])
    assert ctx.falls.name in names
    assert ctx.river.name in names
    refute ctx.auroria.name in names
  end

  test "a search text naming a zone matches the players in its subzones", ctx do
    combo = fn w ->
      w
      |> PacketWriter.write_bits(7, 4)
      |> PacketWriter.write_wide_string("Celestion")
      |> PacketWriter.write_bits(0, 14)
      |> PacketWriter.write_bits(4, 3)
      |> PacketWriter.write_bits(0, 14)
      |> PacketWriter.write_bits(@celestion, 15)
      |> PacketWriter.write_bits(@celestion, 14)
    end

    names = who(ctx.auroria, [combo])
    assert ctx.falls.name in names
    assert ctx.river.name in names
    refute ctx.auroria.name in names
  end
end
