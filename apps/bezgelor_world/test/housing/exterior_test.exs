defmodule BezgelorWorld.Housing.ExteriorTest do
  @moduledoc """
  The house's exterior in ServerHousingResidences (`Housing.Exterior`): the
  house plug's HousingResidenceInfo row, its default roof, entryway, door and
  wallpaper where the player chose nothing that fits, and the remodel checks
  that follow from the row (the client's Remodel lists offer only decor of the
  row's hook types).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Housing, as: Data
  alias BezgelorWorld.Housing.{Exterior, Residence, Rules}

  # Cozy Cassian House -> HousingResidenceInfo 22: Blue Roof (Cassian) 636,
  # Stairs (Cassian) 634, Door (Small, Cassian) 633, wallpaper 68.
  @cozy_cassian 293
  @yard 531
  # Scaled Roof (Cassian), hook type 35 like 636; Western Roof 13, hook type 8.
  @scaled_roof 660
  @western_roof 13

  defp residence(plug, columns \\ %{}) do
    plots =
      Rules.default_plots(35)
      |> Map.new(&{&1.index, &1})
      |> Map.update!(0, &%{&1 | plug_item_id: plug})

    Map.merge(
      %{id: 1, owner_id: 100, name: "Owner's House", property_info_id: 35, plots: plots, decor: %{}},
      Map.merge(Rules.default_remodel(), columns)
    )
  end

  test "every house plug with parts has a HousingResidenceInfo row; the yard has none" do
    assert Data.plug_residence_info(@cozy_cassian) == 22
    assert Data.plug_residence_info(294) == 18
    assert Data.plug_residence_info(298) == 20
    assert Data.plug_residence_info(@yard) == nil

    for p <- Data.plugs(), p.housingPlotTypeId in [43, 44, 45], id = Data.plug_residence_info(p.id) do
      assert %{id: ^id} = Data.residence_info(id)
    end
  end

  test "nothing chosen: the row's id and its default roof, entryway, door and wallpaper" do
    assert %{residence_info_id: 22, roof: 636, entryway: 634, door: 633, wallpaper: 68} =
             Exterior.parts(residence(@cozy_cassian))

    assert %{residence_info_id: 22, roof: 636, entryway: 634, door: 633, wallpaper: 68} =
             Residence.packet_residence(residence(@cozy_cassian))
  end

  test "the player's choice when it fits the house's hooks, else the default" do
    r = residence(@cozy_cassian, %{roof_decor_info_id: @scaled_roof, wallpaper_id: 1})
    assert %{roof: @scaled_roof, entryway: 634, door: 633, wallpaper: 1} = Exterior.parts(r)

    # A roof chosen for another house (Western, hook type 8) can't go on this one.
    r = residence(@cozy_cassian, %{roof_decor_info_id: @western_roof})
    assert %{roof: 636} = Exterior.parts(r)
  end

  test "a plug without a row (the Construction Yard): ResidenceInfoId 0 and the columns as stored" do
    assert %{residence_info_id: 0, roof: 0, entryway: 0, door: 0, wallpaper: 0} =
             Exterior.parts(residence(@yard))

    assert %{residence_info_id: 0, roof: @western_roof} =
             Exterior.parts(residence(@yard, %{roof_decor_info_id: @western_roof}))
  end

  describe "remodel on a house with a row" do
    test "a roof of the house's hook type is bought and stored; the rest stays untouched" do
      r = residence(@cozy_cassian)

      assert {:ok, %{roof_decor_info_id: @scaled_roof} = attrs, [{2, 10_000}]} =
               Rules.remodel(r, %{roof: @scaled_roof, entryway: 0, door: 0, wallpaper: 0}, nil)

      # One remodel column changes; the roof bought and the one it replaced are kept as unlocks.
      assert Map.keys(attrs) |> Enum.sort() == [:roof_decor_info_id, :unlocked_decor]
      assert @scaled_roof in attrs.unlocked_decor

      r = Residence.update(r, attrs)
      assert %{roof: @scaled_roof, entryway: 634, door: 633} = Exterior.parts(r)
    end

    test "a roof of another house's hook type is refused" do
      assert {:error, :invalid_option} =
               Rules.remodel(residence(@cozy_cassian), %{roof: @western_roof}, nil)
    end

    test "the part the house shows now (the default included) changes nothing and costs nothing" do
      assert {:ok, attrs, []} =
               Rules.remodel(residence(@cozy_cassian), %{roof: 636, door: 633, wallpaper: 68}, nil)

      assert attrs == %{}
    end
  end
end
