defmodule BezgelorProtocol.WorldZoneEntryTest do
  @moduledoc """
  A world entry into the zone the session already has (`zone_id` is the spawn's) enters that zone in the zone
  instance. Nothing did: the map puts the player in the zone it has, so `WorldZone.moved/2` saw no change, and
  no ClientZoneChange follows a player who stands still. A tester who used `/c tp npc 54658` (world 51 to 426,
  WorldZone 595, Settler's Reach) and every character who logged in where it logged out never got the zone's
  calls, EnterZone objectives or designed calls ("Ability Training 101" 8944: "No missed call").
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.WorldZone

  @moduletag :no_client_data

  defp arriving(zone_id) do
    %{
      session_data: %{
        world_id: 426,
        instance_id: 1,
        # No entity guid: `entered/2` only records the entry here (the zone instance is the world app's).
        entity_guid: nil,
        entity: %{position: {4334.994, -752.102, -5721.227}},
        zone_id: zone_id,
        zone_reported: false,
        character_name: "Tester"
      }
    }
  end

  defp entry(state) do
    state = update_in(state.session_data, &Map.put(&1, :entered_at_entry, false))

    state
    |> WorldZone.moved(state.session_data.entity.position)
    |> WorldZone.arrived(state.session_data.zone_id)
    |> WorldZone.entry_complete()
  end

  test "a world entry in the session's own zone enters it" do
    state = entry(arriving(595))
    assert state.session_data.entered_at_entry == true
    assert state.session_data.zone_id == 595
  end
end
