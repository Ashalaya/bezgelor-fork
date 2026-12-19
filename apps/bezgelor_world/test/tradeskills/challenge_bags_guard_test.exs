defmodule BezgelorWorld.Crafting.ChallengeBagsGuardTest do
  @moduledoc """
  Two cheap guards around `BezgelorCore.ChallengeBags`, which names Item2 IDs by hand:

    * every ID it names exists in the client's Item2 table (an Item2 change would
      otherwise leave a bag or a reward silently pointing at nothing), and
    * the Challenger's Gear Bags (85149..85244) never fall under its rules, so they
      keep giving gear for the opener's class.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.ChallengeBags
  alias BezgelorData.Store
  alias BezgelorWorld.Crafting.LootBags

  # Challenger's Gear Bags and Crates: Item2Type 449
  @gear_bags 85_149..85_244

  test "every Item2 ID named by the challenge bags exists" do
    missing = Enum.reject(ChallengeBags.item_ids(), &match?({:ok, _}, Store.get(:items, &1)))
    assert missing == []
  end

  test "every challenge bag is a salvageable container (Item2Type 212)" do
    for {id, _} <- bag_rules() do
      assert {:ok, %{type_id: 212}} = Store.get(:items, id)
    end
  end

  test "no Challenger's Gear Bag has a challenge rule and each still gives gear" do
    for id <- @gear_bags do
      refute ChallengeBags.rule(id)
      assert %{gear: {_slot, _level, _quality}} = contents = LootBags.contents(id)
      refute Map.has_key?(contents, :challenge)
    end
  end

  # The bag IDs are the keys of the rule table; item_ids/0 lists them first.
  defp bag_rules do
    for id <- ChallengeBags.item_ids(), rule = ChallengeBags.rule(id), do: {id, rule}
  end
end
