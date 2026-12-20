defmodule BezgelorWorld.LiveEvents.MallRunEndLinesTest do
  @moduledoc """
  The line Papa Phineas says when a SuperMall run is completed (`docs/design/live-events.md`,
  the run-end lines). The recordings show it at the end of a completed run: Papa Phineas says
  638728 and the tracker reads "Complete: Protostar Winterfest!" (recordings D and F). The
  speaker is the announcer the stations already use (creature 68307, Papa Phineas, Protostar Mall
  Announcer). The map script says the line once, when event 679 succeeds; a run that fails says
  nothing.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Scripts.ProtostarWinterfestMapScript

  @event 679
  @phineas_line 638_728
  @announcer 68_307

  test "a completed run has Papa Phineas say the closing line to the players in the event" do
    assert [{:talking_head, :players, {:text, @phineas_line, @announcer}}] =
             ProtostarWinterfestMapScript.on_public_event_finish(@event, :success, nil)
  end

  test "a failed run says nothing" do
    assert [] = finish(@event, :failure)
  end

  test "another event's end says nothing" do
    assert [] = finish(4_242, :success)
  end

  # A script with the hook answers :ok for an event it does not own, and a script without it says
  # nothing either: both are no lines.
  defp finish(event, result) do
    if function_exported?(ProtostarWinterfestMapScript, :on_public_event_finish, 3) do
      case ProtostarWinterfestMapScript.on_public_event_finish(event, result, nil) do
        :ok -> []
        actions -> List.wrap(actions)
      end
    else
      []
    end
  end
end
