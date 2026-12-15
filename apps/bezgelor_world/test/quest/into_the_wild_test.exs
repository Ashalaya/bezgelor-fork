defmodule BezgelorWorld.Quest.IntoTheWildTest do
  @moduledoc """
  "Into the Wild" (5633): after "Scout Wildwood Grove" (8329) come two hidden steps with no text, 8565
  (ActivateEntity, `data` 2815, a group of the A37 Augmentors 26194 and 26325, count 3) and 8566 (nothing to
  use, count 2). The only Augmentors in the spawn data stand some 1200 m from the grove, so scouting it left
  the quest at a blank step nobody could name (GitHub #959: 17 of 21 characters holding it in production sat
  at 1/0/0). Read as the tally of the scouting before it: 8565 is done with it.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Zone.PlayerQuests

  @quest 5633
  # WorldLocation2 17953, the marker of "Scout Wildwood Grove" (radius 75), world 22.
  @grove {-4429.671875, -935.839844, -930.996094}

  defp scout do
    player = %{
      character: %{id: nil, level: 12},
      quests: QuestLog.new([%{id: @quest, state: 1, objectives: [0, 0, 0]}]),
      guid: 1
    }

    {player, _out} = PlayerQuests.moved(player, 22, @grove)
    Enum.find(QuestLog.active(player.quests), &(&1.id == @quest))
  end

  test "scouting Wildwood Grove achieves the quest" do
    assert %{state: 2, objectives: [1, 3, 2]} = scout()
  end

  # A character saved at the blank step before the fix (1/0/0, and 1/1/0 as in a later report from
  # Whitevale) is mended at its next world entry, wherever it stands.
  for saved <- [[1, 0, 0], [1, 1, 0]] do
    test "a log saved at #{inspect(saved)} is achieved at world entry" do
      player = %{
        character: %{id: nil, level: 25},
        quests: QuestLog.new([%{id: @quest, state: 1, objectives: unquote(saved)}]),
        guid: 1
      }

      {player, _out} = PlayerQuests.entered(player)

      assert %{state: 2, objectives: [1, 3, 2]} =
               Enum.find(QuestLog.active(player.quests), &(&1.id == @quest))
    end
  end

  test "switched off, the hidden step stays open" do
    Application.put_env(:bezgelor_world, :into_the_wild_tally, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :into_the_wild_tally) end)
    assert %{state: 1, objectives: [1, 0, 0]} = scout()
  end
end
