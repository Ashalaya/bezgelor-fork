defmodule BezgelorWorld.CreaturePropertiesCacheCostTest do
  @moduledoc """
  A creature's base properties depend only on its Creature2 id and level, and every creature unit built in a
  fight asks for them: the 200 of them must be worked out from client data once, not on every use.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.CreatureProperties

  import BezgelorWorld.Test.CallCount

  test "asking again for a creature's properties at a level reads no client data" do
    [%{id: id} | _] = Store.list(:creature_overrides)
    first = CreatureProperties.properties(id, 17)

    {again, reads} = calls({Store, :get, 2}, fn -> CreatureProperties.properties(id, 17) end)

    assert again == first
    assert reads == 0
  end
end
