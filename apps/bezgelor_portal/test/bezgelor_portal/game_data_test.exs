defmodule BezgelorPortal.GameDataTest do
  use ExUnit.Case, async: true

  alias BezgelorPortal.GameData

  test "worlds have the names players know" do
    assert GameData.world_name(426) == "Northern Wilds"
    assert GameData.world_name(990) == "Everstar Grove"
    assert GameData.world_name(nil) == "Unknown"
  end
end
