defmodule BezgelorWorld.Spell.ClientFlownMovesTest do
  @moduledoc """
  The ForcedMove kinds a player's own client flies (GitHub #322): 6, 7 and 14 along the way the unit is moving, 11 an
  arc along its facing, 15 an arc to a unit (WildStar64.exe 1.7.8, 0x1405d6c10). The client makes the move only for a
  row listed in ServerSpellGo; the server moves nothing. Before, a row of a player's own cast was left out, so the
  Jet Boost of a power suit's bar played its flames and nobody left the ground.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Spell.SupportEffects

  @forced_move 3
  @hit 0x01
  @primary 0x02

  # The thrust of the Anti-Gravity Device's bar (ActionBarShortcutSet 1546), the Halon Ring jetpack's (1571), the
  # toy Sky High, and the leaps on the bars 1526 and 1528.
  @thrust 72_645
  @own %{@thrust => 11, 75_911 => 11, 84_070 => 11, 69_911 => 14, 69_995 => 14}
  # The client's plainest rows of kinds 6 and 7, both on the caster.
  @own_plain %{23_497 => 6, 1_125 => 7}

  # "Directed Trampoline Jumping Spell (For generic script)": kind 15 on the caster, to its primary target.
  @directed 47_702
  # "Eye of the Storm - Knock Back to Eye": kind 15 on the primary target, to the caster (dataBits05 bit 1).
  @to_the_eye 47_365
  # "Inversion Field Float": kind 14 on the primary target, no damage.
  @float 84_160
  # "Frigid Dash (Field)": kind 15 with damage. "Destroy Meteorite": kind 6 on a creature.
  @frigid_dash 80_237
  @meteorite 34_060

  defp moves(spell),
    do: Enum.filter(Store.get_spell4_effects(spell), &(&1.effectType == @forced_move))

  defp move(spell) do
    assert [row] = moves(spell)
    row
  end

  defp unit(guid, type, faction),
    do: %{
      guid: guid,
      type: type,
      faction: faction,
      reputation: %{},
      position: {0.0, 0.0, 0.0},
      rotation: {0.0, 0.0, 0.0}
    }

  defp player(guid \\ 7), do: unit(guid, :player, 167)

  # The rows a cast of `spell` lists for each unit of `hits` (`{unit, flags}`), and the server's own moves.
  defp land(spell, caster, hits) do
    targets = for {unit, flags} <- hits, do: %{unit: unit, flags: flags, effects: []}

    {targets, actions, []} =
      for row <- moves(spell), index <- 0..(length(hits) - 1), reduce: {targets, [], []} do
        {targets, _, _} = acc ->
          t = Enum.at(targets, index)

          if Bitwise.band(t.flags, row.targetFlags) != 0,
            do:
              SupportEffects.apply(@forced_move, row, 1, t, index, %{id: spell}, caster, [], acc),
            else: acc
      end

    {Map.new(targets, &{&1.unit.guid, for(%{entry: row} <- &1.effects, do: row.dataBits00)}),
     actions}
  end

  test "a player's own cast on itself lists the move, and the server moves nothing" do
    for {spell, kind} <- Map.merge(@own, @own_plain) do
      assert %{dataBits00: ^kind} = move(spell)

      assert land(spell, player(), [{player(), @hit + @primary}]) == {%{7 => [kind]}, []},
             "Spell4 #{spell}"
    end
  end

  test "another player's cast moves nobody" do
    for spell <- [@thrust, 75_911] do
      assert land(spell, player(8), [{player(), @primary}]) == {%{7 => []}, []}
    end
  end

  test "a move to a unit goes to the cast's primary target, or to its caster" do
    assert %{dataBits00: 15, targetFlags: 1} = move(@directed)
    landing = unit(9, :creature, 167)

    assert {%{7 => [15], 9 => []}, []} =
             land(@directed, player(), [{player(), @hit}, {landing, @primary}])

    row = move(@to_the_eye)
    assert %{dataBits00: 15, targetFlags: 2} = row
    assert Bitwise.band(row.dataBits05, 1) == 1
    eye = unit(9, :creature, 167)
    refute Faction.units_hostile?(eye, player())
    assert land(@to_the_eye, eye, [{player(), @primary}]) == {%{7 => [15]}, []}
  end

  test "a move to the very unit it moves, or to none, is not listed" do
    assert land(@directed, player(), [{player(), @hit + @primary}]) == {%{7 => []}, []}
    assert land(@directed, player(), [{player(), @hit}]) == {%{7 => []}, []}
    assert land(@to_the_eye, player(), [{player(), @hit + @primary}]) == {%{7 => []}, []}
  end

  test "a creature's cast: listed when it does no damage, not when a hostile one's does" do
    hostile = unit(9, :creature, 170)
    assert Faction.units_hostile?(hostile, player())

    assert %{dataBits00: 14} = move(@float)
    assert land(@float, hostile, [{player(), @primary}]) == {%{7 => [14]}, []}

    assert %{dataBits00: 15} = move(@frigid_dash)
    hits = [{player(), 0x04}, {player(8), @primary}]
    assert land(@frigid_dash, hostile, hits) == {%{7 => [], 8 => []}, []}
  end

  test "a creature is not moved by these kinds" do
    assert %{dataBits00: 6} = move(@meteorite)
    assert land(@meteorite, player(), [{unit(9, :creature, 170), 0x04}]) == {%{9 => []}, []}
  end

  test "a cast with two jumps lists the first" do
    assert [%{dataBits00: 11}, %{dataBits00: 11}] = moves(69_891)
    assert {%{7 => [11]}, []} = land(69_891, player(), [{player(), @hit + @primary}])
  end

  test "in a zone: the player's ServerSpellGo of the thrust carries its jump" do
    zone = start_zone()
    guid = enter(zone, connection())
    collect_packets(300)

    Instance.cast_spell(zone, guid, %{spell4_id: @thrust, target_id: guid, user_initiated: false})
    <<cast_id::little-32, _::bits>> = await_spell_start(@thrust)
    listed = await_go(cast_id, guid)

    assert move(@thrust).id in listed
    assert script_errors(zone) == []
  end

  # The Spell4Effects ids the cast's ServerSpellGo lists for `guid`.
  defp await_go(cast_id, guid) do
    case await_packet(:server_spell_go) do
      <<^cast_id::little-32, _::bits>> = data -> data |> listed() |> Map.get(guid, [])
      _other -> await_go(cast_id, guid)
    end
  end

  # ServerSpellGo: cast id 32, ignore cooldown 1, primary destination 96, count 8, then per unit its id 32, index and
  # flags 8 + 8, instances 16, combat result 4, count 8 of rows: id 19, three times 32, info type 2, one bit (the
  # rows here have no damage result, type 1).
  defp listed(data) do
    {:ok, _head, r} = PacketReader.read_bits(PacketReader.new(data), 32 + 1 + 96)
    {:ok, units, r} = PacketReader.read_bits(r, 8)

    {listed, _r} =
      Enum.map_reduce(times(units), r, fn _, r ->
        {:ok, unit, r} = PacketReader.read_uint32(r)
        {:ok, _, r} = PacketReader.read_bits(r, 8 + 8 + 16 + 4)
        {:ok, rows, r} = PacketReader.read_bits(r, 8)

        {ids, r} =
          Enum.map_reduce(times(rows), r, fn _, r ->
            {:ok, id, r} = PacketReader.read_bits(r, 19)
            {:ok, _, r} = PacketReader.read_bits(r, 3 * 32)
            {:ok, type, r} = PacketReader.read_bits(r, 2)
            assert type != 1
            {:ok, _, r} = PacketReader.read_bits(r, 1)
            {id, r}
          end)

        {{unit, ids}, r}
      end)

    Map.new(listed)
  end

  defp times(0), do: []
  defp times(n), do: 1..n
end
