defmodule BezgelorWorld.LiveEvents.MallLootTest do
  @moduledoc """
  The loot a kill in the SuperMall drops while the killer is boosted (`BezgelorWorld.LevelScaling`):
  the same drops as a real level 50 killing the same turret. The drops come from the creature
  (`Zone.Loot.killed/4`), not from the killer's level, so a boost changes nothing here.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorDb.DataCase
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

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

  # Created after the zone starts (the sandbox checkout happens in start_zone).
  defp character!(level) do
    {_account, character} = DataCase.account_with_character(%{level: level, total_xp: 0})
    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)
    character
  end

  defp turret(zone) do
    eventually(
      fn -> match?([_ | _], creatures_of(zone, @turret, wl(@entry), 100_000.0)) end,
      3_000
    )

    [t | _] = creatures_of(zone, @turret, wl(@entry), 100_000.0)
    t
  end

  # The pinatas the kill dropped in the zone.
  defp drops({world_id, instance_id}) do
    pid = GenServer.whereis(Instance.via_tuple(world_id, instance_id))
    Instance.loot_list(pid).drops
  end

  # A player at `level` in the mall kills a turret; returns the drops it left.
  defp kill_turret(instance_id, level) do
    zone = zone(instance_id)
    character = character!(level)
    player = enter(zone, connection(), id: character.id, position: wl(@entry), character: [level: level])
    t = turret(zone)
    damage(zone, t.entity.guid, player, 100_000_000)
    drops(zone)
  end

  test "a boosted level 10 kill in the mall drops the turret's loot, as a real level 50's does" do
    boosted = kill_turret(4_641, 10)
    control = kill_turret(4_642, 50)

    assert length(control) > 0, "the real level 50's kill dropped nothing: the turret has no loot to test"

    assert length(boosted) > 0,
           "a boosted level 10's kill dropped #{length(boosted)} pinatas (the real 50's dropped #{length(control)})"
  end
end
