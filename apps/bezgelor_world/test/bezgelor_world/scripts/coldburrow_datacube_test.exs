defmodule BezgelorWorld.Scripts.ColdburrowDatacubeTest do
  @moduledoc "Coldburrow Cavern's datacube (Creature2 22286) had no spawn; the script puts it at WorldLocation2 47901."
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorWorld.Scripts.ColdburrowDatacube

  test "load spawns Decelerated Gestation at its WorldLocation2" do
    assert {[{:spawn, 22_286, {x, y, z}, %{tag: :datacube}}], _} = ColdburrowDatacube.on_load(nil)
    assert_in_delta x, 5034.62, 0.01
    assert_in_delta y, -713.30, 0.01
    assert_in_delta z, -5766.74, 0.01
  end
end
