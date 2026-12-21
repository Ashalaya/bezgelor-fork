defmodule BezgelorWorld.Spell.MapTypeCastTest do
  @moduledoc """
  The casts a player cannot start on some kinds of map: their prerequisite (Spell4
  `prerequisiteIdCasterCast`) holds a condition on the map's type (240). The client refuses them itself before
  it sends anything (WildStar64.exe 0x14039a040: the prerequisite at +0x168 of the spell's row, CastResult
  0x97), so the server's answer is the one a player has seen all along.

  Each prerequisite's other conditions are here too, as an ability with one the server misread would be
  refused everywhere.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerSpellCastResult
  alias BezgelorWorld.Spell.{Caster, PlayerProperties, Prerequisite}

  # A map of each type, by World.tbl id.
  @maps %{
    open_world: 426,
    shiphand: 1232,
    community: 3174,
    residence: 1229,
    pvp: 797,
    arena: 1535,
    adventure: 1149,
    warplot_sky: 1940,
    warplot: 1610,
    raid: 1462,
    story: 3045,
    dungeon: 1336
  }
  @pvp [:arena, :pvp, :warplot, :warplot_sky]
  @group_pve [:adventure, :dungeon, :raid]

  # {prerequisite, its casts, the maps of `@maps` where they are refused}
  @casts [
    {17_449, "Settler's Campfire", [32_759, 32_771, 32_772], @pvp},
    {22_735, "Scientist's throw balls", [63_165, 63_170, 63_175, 63_179, 63_184, 63_188],
     @pvp ++ @group_pve},
    {29_441, "Summon Group", [69_692, 69_715, 69_716], @pvp ++ [:community, :residence]},
    {30_462, "Air Brakes", [69_678, 69_680, 69_681], [:dungeon, :raid]},
    {30_463, "vendbot, mailbox, crafting station", [40_752, 58_640, 58_654, 58_655, 70_987],
     @pvp},
    {30_464, "campfire aura, Holographic Distraction",
     [32_760, 32_775, 32_776, 69_724, 69_725, 69_726], @pvp ++ @group_pve},
    {35_231, "Jetpack Jump", [74_979, 74_980, 74_981], [:arena, :dungeon, :pvp, :raid]},
    {35_232, "Horn of the Wicked", [79_551], [:arena, :dungeon, :pvp, :raid]},
    {38_327, "Endosmose Grenade", [82_752], [:arena, :pvp, :warplot] ++ @group_pve}
  ]
  @back_into_the_fray [69_661, 69_664, 69_665]

  # The result of "the caster does not meet the prerequisite" (PrereqCasterCast).
  @prereq_caster_cast 0x97

  defp player(map, facts \\ %{}) do
    Map.merge(
      %{
        guid: 0x2000_0001,
        type: :player,
        entity_type: 20,
        position: {100.0, 0.0, 100.0},
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: 167,
        level: 50,
        health: 3000,
        max_health: 3000,
        shield: 0,
        max_shield: 0,
        properties: PlayerProperties.base(1, 50),
        alive?: true,
        class: 1,
        vitals: %{},
        abilities: [],
        action_set: [],
        auras: [],
        world_id: Map.fetch!(@maps, map),
        world_zone_id: 35
      },
      facts
    )
  end

  # The cast result the caster is told when the cast does not start, else nil.
  defp refusal(spell4_id, unit, request \\ %{}) do
    request =
      Map.merge(%{spell4_id: spell4_id, client_cast_id: 1, target_id: unit.guid}, request)

    {_caster, actions} = Caster.cast(Caster.new(), request, unit, 1_000)

    Enum.find_value(actions, fn
      {:to_caster, :server_spell_cast_result, data} ->
        Enum.find(1..320, &(data == encoded(spell4_id, &1)))

      _ ->
        nil
    end)
  end

  defp encoded(spell4_id, result) do
    packet = %ServerSpellCastResult{
      client_spell_cast_unique_id: 1,
      spell4_id: spell4_id,
      cast_result: result
    }

    {:ok, writer} = ServerSpellCastResult.write(packet, PacketWriter.new())
    PacketWriter.to_binary(PacketWriter.flush_bits(writer))
  end

  defp refused_in(spell4_id, facts \\ %{}),
    do:
      Enum.sort(
        for {map, _} <- @maps,
            refusal(spell4_id, player(map, facts)) == @prereq_caster_cast,
            do: map
      )

  test "the casts with the condition are these, and two the server still cannot decide" do
    named = Enum.flat_map(@casts, fn {_, _, spells, _} -> spells end) ++ @back_into_the_fray

    rows =
      for spell <- Store.list(:spells),
          id = Map.get(Store.get_spell4_casting(spell.id) || %{}, :prerequisiteIdCasterCast) || 0,
          id > 0,
          240 in types(id),
          do: {spell.id, id}

    {decided, open} = Enum.split_with(rows, fn {_, id} -> Prerequisite.handled?(id) end)
    assert Enum.sort(for {spell, _} <- decided, do: spell) == Enum.sort(named)

    # Translocate Beacon, and Invalid Jade Keycard: other conditions without a rule, so no check, as before.
    assert open |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.sort() == [26_796, 38_920]
  end

  test "each is refused on the maps its prerequisite names and on no other" do
    for {_id, name, spells, maps} <- @casts, spell <- spells do
      assert {name, spell, refused_in(spell)} == {name, spell, Enum.sort(maps)}
    end
  end

  # After a login or a teleport to coordinates the player's sub-zone is 0 until the client names one, and it
  # stays 0 outside every named area. The client's walk up the zones finds nothing there, as ours does.
  test "a player in no sub-zone can start each of them where the map allows it" do
    for {_id, name, spells, maps} <- @casts, spell <- spells do
      assert {name, spell, refused_in(spell, %{world_zone_id: 0})} ==
               {name, spell, Enum.sort(maps)}
    end

    for spell <- @back_into_the_fray,
        do: assert(refused_in(spell, %{health: 2250, world_zone_id: 0}) == @pvp)
  end

  test "Back into the Fray is refused above 75% health, and at 75% or below only on PvP maps" do
    for spell <- @back_into_the_fray do
      assert refused_in(spell, %{health: 2250}) == @pvp
      assert refused_in(spell, %{health: 2251}) == Enum.sort(Map.keys(@maps))
    end
  end

  test "the other conditions: combat, the sub-zone and the effects that bar path abilities" do
    home = &refusal(&1, player(:open_world, &2))

    for spell <- [74_979, 74_980, 74_981] do
      assert home.(spell, %{in_combat?: true}) == @prereq_caster_cast
      # "Movement Ability Restriction" (78318), the one spell of group 481.
      assert home.(spell, %{auras: [78_318]}) == @prereq_caster_cast
      assert home.(spell, %{in_combat?: false}) == nil
    end

    for spell <- [32_759, 32_771, 32_772] do
      assert home.(spell, %{world_zone_id: 1799}) == @prereq_caster_cast
      # "Remove Path Abilities & Buffs - Dungeon/Adventure" (68535), group 483.
      assert home.(spell, %{auras: [68_535]}) == @prereq_caster_cast
      assert home.(spell, %{world_zone_id: 35}) == nil
    end

    # Group 479, and Void Slip's mark (71441, group 527).
    for spell <- [69_692, 69_715, 69_716],
        do: assert(home.(spell, %{auras: [70_065]}) == @prereq_caster_cast)

    for spell <- @back_into_the_fray,
        do: assert(home.(spell, %{health: 900, auras: [71_441]}) == @prereq_caster_cast)

    for spell <- @back_into_the_fray,
        do: assert(home.(spell, %{health: 900, auras: [1316]}) == nil)
  end

  test "a cast the server starts itself is not held to it, as before" do
    assert refusal(69_678, player(:dungeon), %{user_initiated: false}) == nil
  end

  # The condition types of a prerequisite, through the ones it names (11).
  defp types(id) do
    # (Some rows name a prerequisite that is not in the table.)
    with {:ok, row} <- Store.get_prerequisite(id) do
      Enum.flat_map(0..2, fn i ->
        case Map.get(row, :"prerequisiteTypeId#{i}") || 0 do
          11 -> types(Map.get(row, :"objectId#{i}"))
          type -> [type]
        end
      end)
    else
      :error -> []
    end
  end
end
