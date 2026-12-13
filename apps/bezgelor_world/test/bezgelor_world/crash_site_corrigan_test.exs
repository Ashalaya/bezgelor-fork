defmodule BezgelorWorld.CrashSiteCorriganTest do
  @moduledoc """
  GitHub #1957 (report 2543): "Locating the Crash Site" (6613, Ellevar) is handed in to a private copy of Corrigan Doon
  (Creature2 30560), who also gives "Identifying the Deceased" (6617) at the shuttle crash site in the Burning Wood. The
  designed spawn stood him on 6613's receiver location, the bar of Lightreach Mission, beside the bar's own Corrigan Doon
  (30140), so players saw two. A correction of the generator (CORRECTED_PLACES) stands him at the crash site, 3 m from the
  Sensor Array Scrap of the quest's last step.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Zone.Creatures

  @ellevar 22
  @private_corrigan 30_560
  @bar_corrigan 30_140
  @sensor_array [-2052.284, -743.0872, -3769.503]
  # WorldLocation2 23609, "the Burning Wood" of 6617's corpses, and its radius.
  @corpses {[-2020.0, -720.0, -3855.0], 101.8}

  defp dist(a, b),
    do: a |> Enum.zip(b) |> Enum.map(fn {x, y} -> (x - y) ** 2 end) |> Enum.sum() |> :math.sqrt()

  test "one Corrigan Doon stands in the bar, and the private copy stands at the crash site" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@ellevar)

    assert [bar] = for(d <- defs, d.creature_id == @bar_corrigan, do: d)
    assert [private] = for(d <- defs, d.creature_id == @private_corrigan, do: d)

    assert dist(private.position, @sensor_array) < 3.5
    assert dist(private.position, bar.position) > 300.0
    {center, radius} = @corpses
    assert dist(private.position, center) < radius
  end
end
