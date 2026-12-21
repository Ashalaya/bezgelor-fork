defmodule BezgelorWorld.Travel.NoAreaTriggersTest do
  @moduledoc """
  The connection keeps no area trigger volumes and checks none on movement. The path that did built
  every WorldLocation2 of the zone as a volume of id 0 at the world's origin, and its events went to
  a dispatcher that did nothing; quests' places are the zone instance's work
  (`Zone.PlayerQuests.moved/3`).
  """
  use ExUnit.Case, async: false

  alias BezgelorProtocol.WorldZone

  # A zone with some 190 locations.
  @zone 4844

  test "entering a zone puts no trigger volumes in the session" do
    state = %{session_data: %{world_id: nil, entity_guid: nil}}

    # The only thing it notes is that this world entry entered a zone (WorldZone.entry_complete/1).
    noted = put_in(state.session_data[:entered_at_entry], true)
    assert WorldZone.entered(state, @zone) == noted
  end
end
