defmodule BezgelorWorld.Quest.QuestChangeCallsSwitchTest do
  @moduledoc """
  With `config :bezgelor_world, quest_change_calls: false` the server-started calls ring on a zone
  entry only, as they did before `PlayerQuests.quest_changed/3`. Not async: the switch is global.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Zone.PlayerQuests

  @caretaker_call 2596
  @world 1387
  @zone 1310

  setup do
    Application.put_env(:bezgelor_world, :quest_change_calls, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :quest_change_calls) end)
    :ok
  end

  defp info(quests) do
    character = %{id: 9, level: 4, race: 12, class: 4, faction_id: 166}
    %{character: character, quests: QuestLog.new(quests)}
  end

  defp calls(out) do
    for {:player, :server_communicator_message, data} <- out do
      {:ok, id, _} =
        BezgelorProtocol.PacketReader.read_bits(BezgelorProtocol.PacketReader.new(data), 15)

      id
    end
  end

  test "switched off: completing 5859 inside the zone rings nothing" do
    base = Enum.map([5856, 5857, 6789, 5868], &%{id: &1, state: 3})
    {info, _} = PlayerQuests.zone_entered(info(base), @world, @zone)

    done = %{id: 5859, state: 3, flags: 0, objectives: [0, 0, 0, 0, 0, 0], reset: nil}
    info = %{info | quests: QuestLog.new(base ++ [done])}

    {_info, out} = PlayerQuests.quest_changed(info, QuestLog.new(base), %{now: 1_000_000_000})
    refute @caretaker_call in calls(out)
    assert out == []
  end

  test "switched off: a zone entry still rings the calls it did" do
    base = Enum.map([5856, 5857, 6789, 5868, 5859], &%{id: &1, state: 3})
    {_info, out} = PlayerQuests.zone_entered(info(base), @world, @zone)
    assert calls(out) != []
  end
end
