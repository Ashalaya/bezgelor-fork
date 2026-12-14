defmodule BezgelorWorld.ScientificRecoveryScanbotsTest do
  @moduledoc """
  "Scientific Recovery" (4515, objective 7585 "Activate Abandoned Scanbot", count 4; GitHub #1080,
  player reports 2051, 2179 and 2349). The capture stands all eight Abandoned Scanbots (Creature2
  21237) 2.1 to 2.6 m under the client's terrain of the Galeras excavation site, where the other
  science bots of the capture stand within 0.3 m of it. A player sees nothing there ("invisible or
  in the ground") and the unit's activate spell reaches 3 m (`activateSpellMaxRange`), which a
  player on the ground cannot do from beside a unit 2.5 m below.

  The designed moves of `designed_spawn_moves.json` put them on the terrain, same x and z. The
  heights are the heightmap's (`tools/terrain/check_spawns.py`).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Zone.Creatures

  @galeras 51
  @scanbot 21_237
  @activate_range 3.0

  # QuestChecklistIdx => {captured position, the terrain's height there}
  @captured %{
    4 => {[5606.428, -999.6881, -3091.1], -997.125},
    7 => {[5602.206, -1010.606, -2966.342], -1008.0},
    1 => {[5522.854, -1009.703, -3029.524], -1007.291},
    8 => {[5494.499, -1011.217, -2970.408], -1008.832},
    0 => {[5410.095, -1012.492, -2982.262], -1010.35},
    2 => {[5634.044, -1001.573, -3052.629], -999.205},
    6 => {[5711.378, -999.0925, -3119.328], -996.583},
    3 => {[5645.886, -1006.918, -2982.771], -1004.375}
  }

  setup_all do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@galeras)
    {:ok, scanbots: Enum.filter(defs, &(&1.creature_id == @scanbot))}
  end

  test "all eight scanbots are still there, each with its own checklist index", %{
    scanbots: scanbots
  } do
    assert length(scanbots) == 8
    assert scanbots |> Enum.map(& &1.quest_checklist_idx) |> Enum.sort() == [0, 1, 2, 3, 4, 6, 7, 8]
  end

  test "each scanbot stands on the terrain, over the spot the capture put it", %{
    scanbots: scanbots
  } do
    for s <- scanbots do
      {[cx, _, cz], ground} = Map.fetch!(@captured, s.quest_checklist_idx)
      [x, y, z] = s.position

      assert_in_delta x, cx, 0.01
      assert_in_delta z, cz, 0.01

      assert_in_delta y, ground, 0.5,
        "scanbot #{s.quest_checklist_idx} stands #{Float.round(y - ground, 2)} m from the terrain"
    end
  end

  test "a player on the ground two metres from a scanbot is within its activate range", %{
    scanbots: scanbots
  } do
    for s <- scanbots do
      {[_, _, _], ground} = Map.fetch!(@captured, s.quest_checklist_idx)
      [x, y, z] = s.position
      distance = :math.sqrt(4.0 + (y - ground) ** 2) * 1.0

      assert distance <= @activate_range, "(#{x}, #{z}) is #{Float.round(distance, 2)} m away"
    end
  end
end
