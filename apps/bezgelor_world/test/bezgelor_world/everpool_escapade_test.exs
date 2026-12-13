defmodule BezgelorWorld.EverpoolEscapadeTest do
  @moduledoc """
  Everpool Escapade (6372, Dominion, Wilderrun, world 22; GitHub #1053, three player reports): "Take Artemis's
  photograph near Giant's Wall" (9771, SpellSuccess, Spell4 33300 "Q6372 - Artemis Zin's Camera", WorldLocation2
  39636). Reports: "Artemis is not at the quest objective location to take the picture"; another player could target
  Artemis but could not use the quest item.

  Artemis Zin (28005) was never captured at the photograph markers: the capture has no 28005 within 100 m of
  WorldLocation2 39636, 21756 or 21757, and the only designed 28005 of the quest's world stand at the receiver locations of
  quests 6271 and 6373. The photograph is a SpellSuccess whose spell is cast at her (`$p(creature=28005)` in the
  objective's text), so the player has nothing to cast it at. The generator places the creature a `$p(creature=N)`
  SpellSuccess objective names on its markers when no spawn of it stands within reach (designed-values.md,
  "Designed spawns").

  The three photograph objectives: 9771 (WorldLocation2 39636), 9768 (21756, "atop the giant vine overlooking Giant's
  Wall") and 9770 (21757, "in Wilderrun Chase"); each is a SpellSuccess on Spell4 33300. 9767 is a TalkTo of
  the same creature at WorldLocation2 21755 (the designed 28381 stands there; not part of this fix).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Zone.Creatures

  @wilderrun 22
  @artemis 28_005

  # The objectives' markers (WorldLocation2, client table), with the table's own radius: the circle a unit stands in.
  @photo_markers %{
    39_636 => {[1577.095459, -767.815735, -2620.014648], 15.322548},
    21_756 => {[1747.511841, -727.20282, -2548.340088], 1.0},
    21_757 => {[2036.664795, -827.532837, -2801.853027], 1.0}
  }

  defp dist(a, b),
    do: a |> Enum.zip(b) |> Enum.map(fn {x, y} -> (x - y) ** 2 end) |> Enum.sum() |> :math.sqrt()

  test "report 1053: Artemis stands at each photograph marker, so the camera has a target" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@wilderrun)
    artemis = for d <- defs, d.creature_id == @artemis, is_list(d.position), do: d.position

    for {marker, {center, radius}} <- @photo_markers do
      assert Enum.any?(artemis, &(dist(&1, center) <= radius)),
             "no Artemis Zin (#{@artemis}) within #{radius} m of WorldLocation2 #{marker}; " <>
               "the photograph (Spell4 33300) has no target there"
    end
  end
end
