defmodule BezgelorWorld.Quest.StarterItemTakenTest do
  @moduledoc """
  Motherly Love (4975): the Ravenok Eggs (Creature2 19277) are offered by the client only while
  the player does not hold the quest's starter item 12662 (`prerequisiteIdAnimState` 7341:
  ItemOnCharacter not equal 12662, the quest untaken or its first step active, an Exile). The
  server kept the starter item on accept, so the eggs were neither highlighted nor usable
  (reports 2152, 2243, 2311, 2333).

  The accept uses the item up;
  abandoning gives it back so the quest can be started again. A quest whose units do not ask
  for it keeps its starter item (Frozen Trophy 3895, item 7099).
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Quest.QuestLog

  @quest 4975
  @item 12_662
  @exile 167

  defp ctx(item_id, quest_id) do
    %{
      level: 18,
      faction: @exile,
      race: 1,
      class: 1,
      item: %{item_id: item_id, quest2_id_activation: quest_id},
      holds_item?: fn id -> id == item_id end
    }
  end

  test "accepting Motherly Love from its starter item uses the item up" do
    assert {:ok, _log, events} = QuestLog.accept(QuestLog.new(), @quest, ctx(@item, @quest))
    assert {:take_item, @item, 1} in events
  end

  test "abandoning Motherly Love gives the starter item back instead of taking it" do
    {:ok, log, _} = QuestLog.accept(QuestLog.new(), @quest, ctx(@item, @quest))
    assert {:ok, _log, events} = QuestLog.abandon(log, @quest)
    assert {:return_item, @item, 1} in events
    refute {:take_item, @item, 1} in events
  end

  test "a quest whose units do not ask for it keeps its starter item on accept" do
    assert {:ok, _log, events} = QuestLog.accept(QuestLog.new(), 3895, ctx(7099, 3895))
    refute Enum.any?(events, &match?({:take_item, 7099, _}, &1))
  end
end
