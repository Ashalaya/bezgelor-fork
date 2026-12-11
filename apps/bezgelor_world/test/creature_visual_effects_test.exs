defmodule BezgelorWorld.CreatureVisualEffectsTest do
  @moduledoc "ServerSpellVisualListAdd after a creature's create (`BezgelorData.CreatureVisualEffects`)."
  use ExUnit.Case, async: true

  alias BezgelorData.CreatureVisualEffects
  alias BezgelorProtocol.Packets.World.ServerSpellVisualListAdd
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Scripts.OpeningDoors.Elements

  test "the listed effects, without the timed ones" do
    assert CreatureVisualEffects.get(9598) == [6523]
    assert CreatureVisualEffects.get(1) == []
    assert CreatureVisualEffects.all() |> Map.values() |> Enum.all?(&(&1 != []))
  end

  # VisualEffect 21486 and 25795 attach Invisible_Despawn.m3 after a delay (2999 and 1800 ms) and
  # never end: a despawn, not a lasting look. Sent at create they made the creature vanish a few
  # seconds after it came into view (#1897: 32791, the Exo-Site N22 scientist clones).
  test "no despawn effect is listed" do
    assert CreatureVisualEffects.get(32791) == []
    for id <- [45959, 45960, 45964, 45971], do: assert(CreatureVisualEffects.get(id) == [])

    listed = CreatureVisualEffects.all() |> Map.values() |> List.flatten()
    refute Enum.any?(listed, &(&1 in [21486, 25795]))
  end

  @tag :no_client_data
  test "Opening Doors gives each invisible assailant its own creation effects" do
    assert CreatureVisualEffects.get(48_059) == [23_434, 23_444, 23_442, 23_446, 23_561]

    assert CreatureVisualEffects.get(48_071) ==
             [23_452, 23_453, 23_458, 23_460, 23_461, 23_462, 23_468]

    assert CreatureVisualEffects.get(48_086) ==
             [23_479, 23_482, 23_483, 23_488, 23_485, 23_493, 23_507, 23_632]

    assert CreatureVisualEffects.get(48_118) == [23_512, 23_514, 23_515, 23_516, 23_517]
  end

  @tag :no_client_data
  test "opening a decanter removes just its own light for the player who used it" do
    position = {-117.004, -143.43, -43.465}
    [remove] = Elements.spent(1, :earth, position)
    assert remove in Elements.stop(1, :earth)
    refute remove in Elements.stop(2)
    assert Elements.spent(1, :fire, position) == []

    assert [{:spawn, 49_105, {-117.004, height, -43.465}, opts}] =
             Enum.filter(Elements.start(1, :earth, position), &match?({:spawn, _, _, _}, &1))

    assert_in_delta height, -140.04, 0.01
    assert opts[:only_for] == 1
    assert remove == {:despawn, {:spawned, opts[:tag]}}
  end

  @tag :no_client_data
  test "the private room helpers have a visual list and a matching cleanup action" do
    rooms = [earth: 2, fire: 2, water_air: 4, chamber: 6]

    for {room, count} <- rooms do
      actions =
        if room == :water_air do
          assert [{:timer, {:water_light, 1}, 250, 0}] = Elements.start(1, room)
          Enum.flat_map(0..3, &Elements.water_light(1, &1))
        else
          Elements.start(1, room)
        end

      spawns = for {:spawn, id, _, opts} <- actions, do: {id, opts}
      assert length(spawns) == count
      assert length(Enum.uniq_by(spawns, fn {_, opts} -> opts[:tag] end)) == count

      for {id, opts} <- spawns do
        assert opts[:only_for] == 1
        assert CreatureVisualEffects.get(id) != []
        assert {:despawn, {:spawned, opts[:tag]}} in Elements.stop(1, room)
      end
    end

    assert CreatureVisualEffects.get(48_869) == [24_067]
    assert CreatureVisualEffects.get(49_041) == [23_935, 24_213, 24_067, 24_016]
  end

  test "the packet is a count and one bit-packed record per effect" do
    write = fn effects ->
      {:ok, writer} =
        ServerSpellVisualListAdd.write(
          %ServerSpellVisualListAdd{effects: effects},
          PacketWriter.new()
        )

      PacketWriter.to_binary(writer)
    end

    assert write.([]) == <<0::little-32>>
    effect = %{effect_id: 1, unit_id: 2, visual_effect_id: 6523}
    # 32 bits of count; then 32 + 32 + 3 * 17 + 32 + 3 * 32 = 243 bits for one record.
    assert byte_size(write.([effect])) == 4 + 31
  end
end
