defmodule BezgelorWorld.Quest.AcademyAwardKillCreditTest do
  @moduledoc """
  "Academy Award" (quest 9777, objective 18742): KillCreature of Wrathbone, `data` 67944, count 1, over
  TargetGroup 12310 (the reward pane) = {67944, 71226}. It is the imbuement quest of the Protogames Academy
  gear (ItemImbuement 39-41), so a worn item gives it and asks for the kill. The instance spawns the
  Veteran form (71226) at veteran difficulty, and the kill credit named only `data`, so a veteran kill of
  the boss never counted: 107 characters held the quest at 0 of 1 and 6 had finished it. The TargetGroup
  lists both Creature2 ids; a member of the objective's own group counts as the creature it names.
  """
  use BezgelorDb.DataCase

  alias BezgelorData.Instances
  alias BezgelorDb.{Accounts, Characters, Realms, Repo}
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorWorld.Imbuements
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @quest 9777
  # An item of ItemImbuement 39 (Item2Imbuement 50596).
  @item 50_596
  @normal 67_944
  @veteran 71_226

  setup do
    {:ok, account} =
      Accounts.create_account(
        "academy#{System.unique_integer([:positive])}@test.com",
        "password123"
      )

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "R", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Academy#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: 3173,
        world_zone_id: 1
      })

    character = %{character | level: 10}
    on_exit(fn -> MemoryStore.reset(character.id) end)

    Repo.insert!(%InventoryItem{
      character_id: character.id,
      item_id: @item,
      container_type: :equipped,
      slot: 16
    })

    BezgelorDb.WornCache.invalidate(character.id)
    {info, _} = PlayerQuests.imbuements_changed(%{character: character, quests: QuestLog.new()})
    {:ok, info: info}
  end

  defp state(info), do: QuestLog.quest_state(PlayerQuests.quest_log(info), @quest)

  test "the gear asks for the quest, and the instance spawns the boss under both ids by difficulty",
       ctx do
    assert [{@quest, _reward} | _] = Imbuements.steps(@item)
    assert state(ctx.info) == QuestLog.state(:accepted)

    instance = Instances.get("protogames-academy")

    ids = fn difficulty ->
      for s <- Instances.spawns(instance, difficulty),
          s.creature_id in [@normal, @veteran],
          do: s.creature_id
    end

    assert ids.(:normal) == [@normal]
    assert ids.(:veteran) == [@veteran]
  end

  test "killing the normal boss counts", ctx do
    {info, _} = PlayerQuests.creature_killed(ctx.info, @normal)
    assert state(info) == QuestLog.state(:completed)
  end

  test "killing the veteran boss, as the instance spawns it, counts", ctx do
    {info, _} = PlayerQuests.creature_killed(ctx.info, @veteran)
    assert state(info) == QuestLog.state(:completed)
  end

  test "another creature does not count", ctx do
    {info, _} = PlayerQuests.creature_killed(ctx.info, 67_977)
    assert state(info) == QuestLog.state(:accepted)
  end
end
