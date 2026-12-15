defmodule BezgelorWorld.Sweep.AuditGiversTest do
  @moduledoc """
  The coverage audit's `giver_no_spawn` (`BezgelorWorld.Sweep.Audit.giver_reasons/1`) names a quest no
  player can take because none of its givers stands in the world. The server takes a quest without a
  giver in two more ways (`BezgelorWorld.Quest.QuestLog`, `check_giver/2`): a communicator call that
  delivers it (`Communicator.offers?/2`), and a task quest (Quest2 type 11) with no starter item, which
  the client's zone UI shows. The audit counted those as blocked.

  "Strange Flowers" (5106, Whitevale): its only giver, Avra Darkos 21861, stands nowhere, but call 4456
  (CommunicatorMessages, client-started, quest 5045 Completed) delivers it; the archived Jabbithole page
  of the quest says "Started by: Call in The Botcave". "The Dominion Did It" (5045) before it is handed
  in by the call too (Quest2 flag 0x8; Jabbithole "Completed by: call"). "Warm Bodies in Thermock Hold"
  (5046) has no call: only the unplaced 21861 gives it, so it stays a gap.

  Offline: the client tables and the spawn data, no server and no database.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Quest.{Communicator, Info, QuestLog, Relations}
  alias BezgelorWorld.Sweep.Audit

  @dominion_did_it 5045
  @warm_bodies 5046
  @strange_flowers 5106
  @avra 21_861
  @call 4456
  @welcome_to_crimson_isle 9131

  setup_all do
    Relations.warm()
    :ok
  end

  defp player(log), do: %{level: 23, class: 1, race: 1, faction: 167, log: log}

  test "Strange Flowers is delivered by call 4456 once The Dominion Did It is handed in" do
    assert Relations.givers(@strange_flowers) == [@avra]
    assert @call in Enum.map(Communicator.delivering(@strange_flowers), & &1.id)

    {:ok, info} = Info.get(@dominion_did_it)
    assert Info.communicator_received?(info)

    accepted = player(QuestLog.new([%{id: @dominion_did_it, state: 1, objectives: [0, 0, 0]}]))
    completed = player(QuestLog.new([%{id: @dominion_did_it, state: 3}]))
    refute Communicator.offers?(@strange_flowers, accepted)
    assert Communicator.offers?(@strange_flowers, completed)
  end

  test "a quest a communicator call delivers is not giver_no_spawn" do
    assert Audit.giver_reasons(@strange_flowers) == []
  end

  test "a task quest with no starter item is not giver_no_spawn" do
    assert Audit.giver_reasons(@welcome_to_crimson_isle) == []
  end

  test "a quest only an unplaced giver offers still is" do
    assert Communicator.delivering(@warm_bodies) == []
    assert [%{code: "giver_no_spawn", givers: [@avra]}] = Audit.giver_reasons(@warm_bodies)
  end
end
