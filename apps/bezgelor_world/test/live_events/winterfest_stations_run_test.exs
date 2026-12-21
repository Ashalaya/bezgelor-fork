defmodule BezgelorWorld.LiveEvents.WinterfestStationsRunTest do
  @moduledoc """
  The SuperMall's station BATTERIES NOT INCLUDED over the data (world 3094): every unit it relies on
  is placed in the instance document (`instances/protostar-supermall.json`) as many times as it
  needs, so a unit placed nowhere fails here.

  The station is closed: it is not in the run's list of finished stations. The checks that a run
  draws it come with the change that opens it.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorData.Instances
  alias BezgelorWorld.WinterfestStations

  @mall 3094

  defp placed_counts do
    @mall
    |> Instances.for_world()
    |> Instances.spawns(:normal)
    |> Enum.frequencies_by(& &1.creature_id)
  end

  test "every unit a station relies on is placed in the instance document, as many as it needs" do
    counts = placed_counts()

    # The units the station's data names (Creature2 ids), each placed at least as often as needed.
    needs = %{
      batteries: %{68_226 => 22}
    }

    for {station, wanted} <- needs, {creature, count} <- wanted do
      placed = Map.get(counts, creature, 0)

      assert placed >= count,
             "#{station}: Creature2 #{creature} is placed #{placed} time(s) in the instance document, needs #{count}"

      assert creature in WinterfestStations.creature_ids(station)
    end
  end
end
