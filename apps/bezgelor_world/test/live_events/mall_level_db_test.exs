defmodule BezgelorWorld.LiveEvents.MallLevelDbTest do
  @moduledoc """
  What a boosted player (the SuperMall's level 50 rule, `BezgelorWorld.LevelScaling`) keeps and
  saves. While boosted, a player earns no kill experience (the mall is not a levelling shortcut),
  and what the database holds for it is its real level and real experience, whether it left, died,
  or disconnected inside the mall. A server restart loses the zone's state, so only the row is left;
  it is read back here after the zone has released the player (not a live restart: not tested so).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorDb.Characters
  alias BezgelorDb.DataCase
  alias BezgelorDb.WriteBehind
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance
  alias BezgelorWorld.Zone.InstanceSupervisor

  @mall 3094
  @entry 47_085
  @turret 72_396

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

  # What the zone saved as the character's experience and level (the quest store: the database in
  # production, MemoryStore in tests). Nothing saved is the character as it was: 1000 XP, level 10.
  defp zone_saved(character_id) do
    dump = MemoryStore.dump(character_id)
    {Map.get(dump, :total_xp, 1_000), Map.get(dump, :level, 10)}
  end

  # The character as the database holds it after the zone has written what it had (the connection
  # flushes the same queue when it logs out).
  defp saved(character_id) do
    WriteBehind.flush(character_id)
    Characters.get_character(character_id)
  end

  # Created in the test process, which owns the database sandbox (a setup block runs first).
  defp character! do
    {_account, character} = DataCase.account_with_character(%{level: 10, total_xp: 1_000})
    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)
    character
  end

  # A living turret of the mall, as the player sees it from the entry.
  defp turret(zone) do
    eventually(
      fn -> match?([_ | _], creatures_of(zone, @turret, wl(@entry), 100_000.0)) end,
      3_000
    )

    [t | _] = creatures_of(zone, @turret, wl(@entry), 100_000.0)
    t
  end

  defp enter_boosted(zone, character) do
    enter(zone, connection(), id: character.id, position: wl(@entry), character: [level: 10])
  end

  test "a boosted level 10 earns no kill experience for a turret, and the saved row keeps 1000 XP" do
    zone = zone(4_601)
    character = character!()
    player = enter_boosted(zone, character)

    t = turret(zone)
    damage(zone, t.entity.guid, player, 100_000_000)

    assert {:ok, _} = Instance.leave(zone, player)
    row = saved(character.id)

    assert zone_saved(character.id) == {1_000, 10},
           "the zone saved #{inspect(zone_saved(character.id))} after a boosted kill (must be 1000 XP, level 10)"

    assert row.total_xp == 1_000,
           "a boosted level 10 killing a turret gained #{row.total_xp - 1_000} XP (must be 0)"

    assert row.level == 10
  end

  test "leaving (a logout, or a disconnect that leaves the zone) saves the real level and XP" do
    zone = zone(4_602)
    character = character!()
    player = enter_boosted(zone, character)
    assert {:ok, _entity, _airborne?} = Instance.leave_status(zone, player)

    row = saved(character.id)
    assert row.level == 10
    assert row.total_xp == 1_000
  end

  test "after a death in the mall the saved row is the real level and XP" do
    zone = zone(4_603)
    character = character!()
    player = enter_boosted(zone, character)

    assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
    assert {:ok, _} = Instance.leave(zone, player)

    row = saved(character.id)
    assert row.level == 10
    assert row.total_xp == 1_000
  end

  test "a simulated server restart in the mall: the reloaded row is the real level and XP" do
    zone = zone(4_605)
    character = character!()
    player = enter_boosted(zone, character)
    t = turret(zone)
    damage(zone, t.entity.guid, player, 100_000_000)

    # The restart: the zone process goes away with its state, the player is not left. Only the row
    # and the zone's saved experience are left to load.
    :ok = InstanceSupervisor.stop_instance(@mall, 4_605)

    reloaded = saved(character.id)
    assert reloaded.level == 10, "reloaded level #{reloaded.level}, not the real 10"
    assert reloaded.total_xp == 1_000, "reloaded XP #{reloaded.total_xp}, not 1000"
    assert zone_saved(character.id) == {1_000, 10}
  end
end
