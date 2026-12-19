defmodule BezgelorWorld.LiveEvents.WinterfestFerrisWheelTest do
  @moduledoc """
  The Ferris Wheel station of the SuperMall in the Sky (public event 679, world 3094): the
  Festive Slank Nests (PublicEventObjective 4488, type 3, count 14, the nests of TargetGroup
  12343), the unique Mall Slank (4489, TargetGroup 12400) and the Festive Slanks and Nest Slanks
  (4566, count 20, TargetGroup 12344), found "outside at the Ferris Wheel Heights" through the
  gather marker of objective 4567.

  First test of the task: the units the station counts must stand in the mall's instance
  (`instances/protostar-supermall.json`). They do not: none of the creatures below is placed.
  The next tests are the station's own (the 679 lines, the capture ability, the success and the
  timeout of 4488 at 140 s and of 4489 at 60 s).
  """
  use ExUnit.Case, async: true

  @instance Path.expand("../../../bezgelor_data/priv/data/instances/protostar-supermall.json", __DIR__)

  # TargetGroup 12343 (type 1): the three Festive Slank Nests of objective 4488.
  @nests [68_124, 68_140, 68_141]
  # TargetGroup 12344 (type 1): Festive Slank 68121, Mall Slank 68123, Nest Slank 72562 (objective 4566);
  # 68123 is also TargetGroup 12400, the unique Mall Slank of objective 4489.
  @slanks [68_121, 68_123, 72_562]
  # Creature 68397, "Gather Marker PO4567 Slanks": where the gather objective 4567 sends the players.
  @gather_marker 68_397

  defp placed do
    @instance |> File.read!() |> Jason.decode!() |> Map.fetch!("spawns") |> MapSet.new(& &1["creature_id"])
  end

  for {label, ids} <- [nests: @nests, slanks: @slanks, gather_marker: [@gather_marker]], id <- ids do
    test "Ferris Wheel: #{label} creature #{id} is placed in the SuperMall's instance" do
      assert MapSet.member?(placed(), unquote(id)),
             "creature #{unquote(id)} (#{unquote(label)} of the Ferris Wheel station) is placed nowhere in " <>
               "protostar-supermall.json; the station cannot be played without it"
    end
  end
end
