defmodule BezgelorWorld.Spell.PrerequisiteMapTypeTest do
  @moduledoc """
  Prerequisite type 240, the type of the map the unit is in (World.tbl `type`), on the rows that use it: the
  Settler buffs' (22735), the vendbot's (30463), Air Brakes' (30462), the Grodga whistle's (35232), Summon
  Group's (29441) and those of the potions for adventures and dungeons (43393, 43394).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Prerequisite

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
  @types %{
    open_world: 0,
    shiphand: 1,
    community: 2,
    pvp: 3,
    arena: 3,
    residence: 5,
    adventure: 6,
    warplot_sky: 7,
    warplot: 8,
    raid: 9,
    story: 10,
    dungeon: 11
  }

  @open [:community, :open_world, :residence, :shiphand, :story]
  @pvp [:arena, :pvp, :warplot, :warplot_sky]

  # The maps of `@maps` where prerequisite `id` holds for a unit with `facts`.
  defp holds_in(id, facts \\ %{}) do
    for {name, world} <- @maps,
        unit = Map.merge(%{world_id: world, world_zone_id: 35, auras: []}, facts),
        Prerequisite.met?(id, unit),
        do: name
  end

  test "the maps have these types" do
    for {name, world} <- @maps do
      assert {:ok, %{type: type}} = Store.get_world(world)
      assert {name, type} == {name, @types[name]}
    end
  end

  test "a Settler's buff holds outside dungeons, raids, adventures, PvP maps and Warplots" do
    assert Enum.sort(holds_in(22_735)) == @open
    assert Enum.sort(holds_in(30_464)) == @open
  end

  test "each of the other rows holds where its failure text says" do
    # "Can't use in a Warplot."
    assert Enum.sort(holds_in(30_463)) == Enum.sort([:adventure, :dungeon, :raid | @open])
    assert Enum.sort(holds_in(30_462)) == Enum.sort([:adventure | @open] ++ @pvp)

    # "You cannot use this in an instance."
    assert Enum.sort(holds_in(35_232)) == Enum.sort([:adventure, :warplot, :warplot_sky | @open])

    assert holds_in(43_393) == [:adventure]
    assert holds_in(43_394) == [:dungeon]

    # Summon Group: not at home either.
    assert Enum.sort(holds_in(29_441)) ==
             Enum.sort([:adventure, :dungeon, :open_world, :raid, :shiphand, :story])
  end

  test "a world without a row reads type 0, and a unit that is in no world is not evaluated" do
    assert Prerequisite.met?(35_232, %{world_id: 999_999})
    refute Prerequisite.met?(43_394, %{world_id: 999_999})
    assert {:ok, _, conditions} = Prerequisite.trace(43_394, %{})
    assert [:unhandled] = for({{240, _, _, _}, answer} <- conditions, do: answer)
  end
end
