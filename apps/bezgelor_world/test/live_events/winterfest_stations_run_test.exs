defmodule BezgelorWorld.LiveEvents.WinterfestStationsRunTest do
  @moduledoc """
  The SuperMall's two stations (BATTERIES NOT INCLUDED, BOGO) in the run (public event 679, world 3094)
  and over the data:

    * each station joins the draw: a drawn run reaches its gather and its main objective, so the
      station is played in a real run, not only in its own zone test;
    * every unit a station relies on is placed in the instance document (`instances/protostar-supermall.json`)
      as many times as the station needs, so a unit placed nowhere fails here.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorData.Instances
  alias BezgelorWorld.PublicEvent.{Definitions, Run}
  alias BezgelorWorld.WinterfestStations

  @mall 3094
  @event 679

  # {station, gather, main objective}
  @stations [{:batteries, 4562, 4581}, {:bogo, 4573, 4475}]

  defp definition, do: Definitions.get(@event)

  defp placed_counts do
    @mall
    |> Instances.for_world()
    |> Instances.spawns(:normal)
    |> Enum.frequencies_by(& &1.creature_id)
  end

  test "each station joins the draw: a drawn run plays its gather and its main objective" do
    seqs = for seed <- 1..300, do: Run.draw(definition(), seed).sequence

    for {station, gather, main} <- @stations do
      drawn = Enum.filter(seqs, &(gather in List.flatten(&1)))

      assert drawn != [], "#{station} (gather #{gather}) is never drawn in 300 runs"

      assert Enum.all?(drawn, fn seq -> main in List.flatten(seq) end),
             "#{station}: a drawn run plays its gather but not its main objective #{main}"
    end
  end

  test "a finished station is one the run may draw, and each is in the run's pool" do
    pool = Run.pool(definition()) |> Enum.map(&hd/1)

    for {station, gather, _main} <- @stations do
      assert gather in pool, "#{station}: its gather #{gather} is not among the finished stations"
    end
  end

  test "every unit a station relies on is placed in the instance document, as many as it needs" do
    counts = placed_counts()

    # The units the station's data names (Creature2 ids), each placed at least as often as needed.
    needs = %{
      batteries: %{68_226 => 22},
      bogo: %{68_959 => 1, 68_113 => 8, 68_133 => 6, 68_184 => 6}
    }

    for {station, wanted} <- needs, {creature, count} <- wanted do
      placed = Map.get(counts, creature, 0)

      assert placed >= count,
             "#{station}: Creature2 #{creature} is placed #{placed} time(s) in the instance document, needs #{count}"

      assert creature in WinterfestStations.creature_ids(station)
    end
  end
end
