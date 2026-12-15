defmodule BezgelorWorld.Quest.LucidosLastNapTest do
  @moduledoc """
  "Lucido's Last Nap" (7148, Malgrave, GitHub 1073): reports said that killing Carmine Lucido (34803) did not
  complete the quest, that the quest then showed a step with no objectives, and that it could not be turned in
  to Treasure Hunter Pallavi (34752). Every report had objective 13426 at 0/1.

  The quest's four objectives, in order:

    * 13425, ActivateEntity, hidden, sequential, `data` 0, marker 27059 (Lucido's Leisure): "(invisible
      objective to hide objective 1 until objective 3 is completed)";
    * 13207, ActivateEntity, sequential, TargetGroup 6413 = Lucido: "Take $(vitem=317) from Lucido";
    * 13426, VirtualCollect (32), hidden, `data` 317, no TargetGroup, no marker: "(invisible to get Lucido to
      drop his vitual item)";
    * 13202, KillCreature 34803: "Kill Lucido".

  13426 names no unit, so nothing could drive it and the quest stayed Accepted after the kill with only a hidden
  step left. It completes with the quest's other steps since a71a0fcf0 (`Info.undriven?/1`).
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.Characters
  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @quest 7148
  @lucido 34_803
  @pallavi 34_752
  @malgrave 1061
  # Lucido's Leisure, WorldLocation2 27059 (radius 20 m), where Lucido naps.
  @leisure {3066.77, -806.85, 4584.59}

  defp info(character, quests) do
    %{
      character: %{
        id: character.id,
        level: 43,
        total_xp: character.total_xp || 0,
        rest_bonus_xp: 0,
        race: character.race,
        class: character.class,
        faction_id: 166
      },
      quests: QuestLog.new(quests),
      guid: 1
    }
  end

  defp quest(info), do: info.quests |> QuestLog.active() |> Enum.find(&(&1.id == @quest))

  setup do
    {_account, character} = account_with_character()
    {:ok, character: Characters.get_character(character.id)}
  end

  test "the objectives are the ones the reports name" do
    {:ok, info} = Info.get(@quest)
    assert Enum.map(info.objectives, & &1.id) == [13_425, 13_207, 13_426, 13_202]
    hidden = Enum.at(info.objectives, 2)
    assert Info.hidden?(hidden) and Info.undriven?(hidden)
  end

  test "killing Lucido in his Leisure achieves the quest and Pallavi takes it", %{character: c} do
    info = info(c, [%{id: @quest, state: 1, flags: 2, objectives: [0, 0, 0, 0], reset: nil}])

    {info, _out} = PlayerQuests.moved(info, @malgrave, @leisure)
    {info, _out} = PlayerQuests.creature_killed(info, @lucido)

    assert quest(info).objectives == [1, 1, 1, 1]
    assert quest(info).state == QuestLog.state(:achieved)

    {info, out} = PlayerQuests.complete(info, @quest, 0, false, %{visible_creatures: [@pallavi]})

    assert out != []
    assert QuestLog.quest_state(info.quests, @quest) == QuestLog.state(:completed)
  end
end
