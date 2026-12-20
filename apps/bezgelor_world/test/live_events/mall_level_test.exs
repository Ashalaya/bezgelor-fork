defmodule BezgelorWorld.LiveEvents.MallLevelTest do
  @moduledoc """
  The level rule of a world whose flags have bit 8 (the SuperMall, world 3094; Shade's Eve, 3044):
  a player below 50 plays at effective level 50 for as long as it is in the world. The real level
  stays for everything else (experience, quests, rewards, ability and gear level checks).

  Derived, not read from the client: World.json has flag 8 on 3044 and 3094 only; the 2015 guide of
  Shade's Eve says the instance is level 50 with those below the cap boosted up. The player's base
  properties are those of level 50, its gear counts at its own power (variant a).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.LevelScaling
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Spell.PlayerProperties
  alias BezgelorWorld.Zone.Instance

  @mall 3094
  @entry 47_085
  @class 1

  setup do
    id = 975_800_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp zone(instance_id) do
    start_zone(
      world_id: @mall,
      instance_id: instance_id,
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  # The health of a character at a level, the way the zone computes its maximum (no gear).
  defp max_health_at(level) do
    PlayerProperties.for_character(%{level: level, class: @class}, nil, level)
    |> PlayerProperties.max_health()
  end

  describe "LevelScaling.boost_level/2" do
    test "a world with flag 8 boosts a player below 50 to 50" do
      assert LevelScaling.boost_level(@mall, 10) == 50
      assert LevelScaling.boost_level(@mall, 49) == 50
    end

    test "a player at 50 or above is not boosted" do
      assert LevelScaling.boost_level(@mall, 50) == nil
      assert LevelScaling.boost_level(@mall, 60) == nil
    end

    test "a world without flag 8 does not boost" do
      # World 1 is Nexus, which has no flag 8.
      assert LevelScaling.boost_level(1, 10) == nil
    end

    test "the boost is not a scaling down: rally and mentoring keep their own rule" do
      assert LevelScaling.normalize(50, 10) == nil
      assert LevelScaling.normalize(10, 50) == 10
    end
  end

  test "a level 10 player entering the SuperMall is at effective level 50", %{id: id} do
    zone = zone(4_401)
    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 10])

    {:ok, e} = Instance.get_entity(zone, player)

    assert e.max_health == max_health_at(50),
           "a level 10 player in the SuperMall has max health #{e.max_health}, not the level 50 #{max_health_at(50)} (its own level 10 is #{max_health_at(10)})"
  end

  test "a player at 50 is unchanged by the rule", %{id: id} do
    zone = zone(4_402)
    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 50])

    {:ok, e} = Instance.get_entity(zone, player)
    assert e.max_health == max_health_at(50)
  end
end
