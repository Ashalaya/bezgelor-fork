defmodule BezgelorWorld.EverpoolEscapadeTest do
  @moduledoc """
  Everpool Escapade (6372, Dominion, Wilderrun, world 22; GitHub #1053, three player reports): "Take Artemis's
  photograph near Giant's Wall" (9771, SpellSuccess, Spell4 33300 "Q6372 - Artemis Zin's Camera", WorldLocation2
  39636). Reports: "Artemis is not at the quest objective location to take the picture"; another player could target
  Artemis but could not use the quest item.

  The camera, Spell4 33300, may only be cast at the units of its Spell4Base `targetGroupIdCastGroup`, TargetGroup 3163
  ("You can't photograph that."): Creature2 28381 ("Q6372 - Artemis Zin - OBJ 1, OBJ 2"), 58714 ("... OBJ 4") and
  48853 ("... Wilderrun - Tract 1 - OBJ 0"). The client refuses any other target with "Invalid Target"
  (Spell4CastResult 89, TargetGroup), the named Artemis Zin (28005, "Rally Point", the quest's giver) included. The
  objective text names 28005 only for the pronoun ("Take her photograph"). The server never checks the group
  (`instance.ex` only asks that an open objective calls for the spell), so the units have to stand there.

  None of the three was captured at the photograph markers (the capture holds 28381 only at the receiver of
  objective 9767, WorldLocation2 21755, and none of 48853 or 58714). The generator places a SpellSuccess objective's
  cast-group units on its markers when none stands within reach (designed-values.md, "Designed spawns").

  The three photograph objectives: 9771 (WorldLocation2 39636, the quest's objective 0), 9768 (21756, "atop the giant
  vine overlooking Giant's Wall", objective 2) and 9770 (21757, "in Wilderrun Chase", objective 4); each is a
  SpellSuccess on Spell4 33300. 9767 is a TalkTo of 28381 at WorldLocation2 21755 (the designed 28381 stands there; not
  part of this fix). Each unit's description names the objectives it serves.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Zone.Creatures

  @wilderrun 22

  # Spell4Base 19296 (Spell4 33300) `targetGroupIdCastGroup` = TargetGroup 3163, type 1 (Creature2 ids).
  @cast_group [28_381, 58_714, 48_853]

  # Each photograph objective's own unit (Creature2 description "Q6372 - Artemis Zin - OBJ n"; the quest's objective index).
  @objective_unit %{39_636 => 48_853, 21_756 => 28_381, 21_757 => 58_714}

  # The objectives' markers (WorldLocation2, client table), with the table's own radius: the circle a unit stands in.
  @photo_markers %{
    39_636 => {[1577.095459, -767.815735, -2620.014648], 15.322548},
    21_756 => {[1747.511841, -727.20282, -2548.340088], 1.0},
    21_757 => {[2036.664795, -827.532837, -2801.853027], 1.0}
  }

  defp dist(a, b),
    do: a |> Enum.zip(b) |> Enum.map(fn {x, y} -> (x - y) ** 2 end) |> Enum.sum() |> :math.sqrt()

  setup_all do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@wilderrun)
    %{defs: defs}
  end

  defp standing_at(defs, creature_ids, {center, radius}) do
    for d <- defs,
        d.creature_id in creature_ids,
        is_list(d.position),
        dist(d.position, center) <= radius,
        do: d.creature_id
  end

  test "report 1053: a unit of the camera's cast group stands at each photograph marker", %{
    defs: defs
  } do
    for {marker, bounds = {_center, radius}} <- @photo_markers do
      assert standing_at(defs, @cast_group, bounds) != [],
             "no unit of TargetGroup 3163 #{inspect(@cast_group)} within #{radius} m of WorldLocation2 #{marker}; " <>
               "the client refuses every other target of the photograph (Spell4 33300) as an invalid target"
    end
  end

  test "report 1053: each marker has the unit of its own objective", %{defs: defs} do
    for {marker, bounds} <- @photo_markers do
      unit = Map.fetch!(@objective_unit, marker)

      assert unit in standing_at(defs, [unit], bounds),
             "Creature2 #{unit} (Q6372 objective unit) does not stand at WorldLocation2 #{marker}"
    end
  end
end
