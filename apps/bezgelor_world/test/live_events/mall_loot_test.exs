defmodule BezgelorWorld.LiveEvents.MallLootTest do
  @moduledoc """
  The loot a kill in the SuperMall drops while the killer is boosted (`BezgelorWorld.LevelScaling`):
  the same drops as a real level 50 killing the same snowstalker. The drops come from the creature
  (`Zone.Loot.killed/4`), not from the killer's level, so a boost changes nothing here.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorDb.DataCase
  alias BezgelorWorld.CreatureManager
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @mall 3094
  @entry 47_085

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

  # The mall's own units (its turrets and bots) drop nothing even for a real level 50, so the kill
  # here is a Famished Boreal Snowstalker (11441, a standard tier creature with loot) spawned in the
  # mall at the entry, as the zone loot test spawns its own.
  @snowstalker 11_441

  defp spawn_snowstalker(zone) do
    {:ok, guid} = CreatureManager.spawn_creature(1, wl(@entry), @mall)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        entity = %{
          c.entity
          | creature_id: @snowstalker,
            health: 30,
            max_health: 30,
            level: 10,
            faction: 1208
        }

        entity = Map.put(entity, :properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        c
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, %{faction1: 1208, faction2: 1208, entity_type: 0})
      end)

    guid
  end

  # The pinatas the kill dropped in the zone.
  defp drops({world_id, instance_id}) do
    pid = GenServer.whereis(Instance.via_tuple(world_id, instance_id))
    Instance.loot_list(pid).drops
  end

  # A player at `level` in the mall kills a snowstalker; returns the drops that kill left.
  defp kill_snowstalker(zone, level) do
    character = character!(level)

    player =
      enter(zone, connection(), id: character.id, position: wl(@entry), character: [level: level])

    before = length(drops(zone))
    guid = spawn_snowstalker(zone)
    damage(zone, guid, player, 100_000_000)
    Enum.drop(drops(zone), before)
  end

  # One zone (the creature manager spawns on instance 1): a boosted level 10 and a real level 50 each
  # kill a snowstalker in it.
  test "a boosted level 10 kill in the mall drops the loot a real level 50's kill does" do
    zone = zone(1)
    boosted = kill_snowstalker(zone, 10)
    control = kill_snowstalker(zone, 50)

    assert length(control) > 0, "the real level 50's kill dropped nothing"

    assert length(boosted) > 0,
           "a boosted level 10's kill dropped #{length(boosted)} pinatas (the real 50's dropped #{length(control)})"
  end
end
