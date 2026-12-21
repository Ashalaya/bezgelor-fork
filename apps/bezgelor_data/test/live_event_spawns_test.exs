defmodule BezgelorData.LiveEventSpawnsTest do
  @moduledoc """
  `apps/bezgelor_data/priv/data/designed_live_event_spawns.json` is current:
  `tools/designed_spawns/live_event_top_ups.py --check`.

  The file places the units a live event's quests use, and the tool tops each activation
  objective up to its `count` on the objective's own markers, as `tools/designed_spawns/generate.py`
  does for `designed_spawns.json` (docs/design/designed-values.md, "An activation objective is
  topped up to its `count` on its own markers"): a used unit counts once until it respawns, so
  `count` distinct units have to stand for the step to be doable. Dicey Deliveries (9758 Exile,
  9759 Dominion) counts eight deliveries and the client's TargetGroup holds four package
  recipients, so eight units stand.

  The tool reads the client tables, which a public clone does not have; it is skipped there.
  """
  use ExUnit.Case, async: false

  @on_ground 1.0

  # The package recipients of the two Dicey Deliveries steps (QuestObjective 18688, 18728).
  @dicey_creatures [67_660, 67_671, 67_674, 67_676, 67_677, 67_867, 67_868, 67_869]

  @root Path.expand("../../..", __DIR__)
  @tool Path.join(@root, "tools/designed_spawns/live_event_top_ups.py")
  @spawns Path.join(@root, "apps/bezgelor_data/priv/data/designed_live_event_spawns.json")

  # The steps of the two Dicey Deliveries quests that count more than one: the objective, its
  # count, the creatures it names and the world its markers are in.
  @steps [
    {9758, 18_688, 8, [67_660, 67_671, 67_674, 67_676], 51},
    {9759, 18_728, 8, [67_677, 67_867, 67_868, 67_869], 22}
  ]

  # Every unit a dicey delivery relies on, and the world it must stand in: the clerk who gives and
  # receives both quests, the two uniforms, and the package recipients.
  @units [
    {67_511, 51},
    {67_511, 22},
    {67_652, 51},
    {67_866, 22},
    {67_660, 51},
    {67_671, 51},
    {67_674, 51},
    {67_676, 51},
    {67_677, 22},
    {67_867, 22},
    {67_868, 22},
    {67_869, 22}
  ]

  # The file names the quests it has been topped up for (`top_up_quests`), so the tool's own
  # default is the whole of what the file holds: another change adds its quests' ids to that list
  # and its rows, and this check stays exact.
  test "the committed live event spawn file is what the top-up tool writes" do
    if python = System.find_executable("python3") do
      {out, status} =
        System.cmd(python, ["-I", @tool, "--check"], stderr_to_stdout: true, cd: @root)

      assert status == 0, out
    else
      IO.puts("python3 not found: skipping the live event spawn check")
    end
  end

  test "every unit the two quests use stands in the world they are played in" do
    spawns = event_spawns()

    for {creature_id, world} <- @units do
      assert Enum.any?(spawns, &(&1["creature_id"] == creature_id and &1["world_id"] == world)),
             "creature #{creature_id} is placed nowhere in world #{world}"
    end
  end

  test "each delivery step has its count of package recipients standing" do
    spawns = event_spawns()

    for {quest, objective, count, creatures, world} <- @steps do
      standing =
        spawns
        |> Enum.filter(&(&1["world_id"] == world and &1["creature_id"] in creatures))
        |> length()

      assert standing >= count,
             "quest #{quest}'s delivery step #{objective} counts #{count} and #{standing} " <>
               "package recipients stand in world #{world}"
    end
  end

  # A top-up unit of one of the two Dicey Deliveries steps stands where the unit of its creature the
  # file already placed stands: its height is that unit's. A step's second unit of a creature copies
  # the first one's `entity_type`, `area_id` and `level`; it copies its height too, so siblings of one
  # marker stand on one floor.
  #
  # The marker's own height is not that floor. WorldLocation2 48630 of Illium hangs 14.6 m under the
  # plaza its units stand on, and Thayd's 47387 and 47388 are 12 m under and 5.3 m over theirs: a unit
  # at the marker's height stands where the client offers it to no player who stands on the plaza (its
  # reach is 5 m, `BezgelorWorld.Zone.ReachLog`). The top-up's goal is that both units of a marker are
  # reachable from it, which the generator's ring alone does not give on a marker the client draws off
  # the ground. (The other Winterfest dailies' top-ups are another change's.)
  test "a topped-up package recipient stands on the floor of the recipient already placed" do
    spawns = event_spawns()

    for row <- top_ups(spawns), row["creature_id"] in @dicey_creatures do
      sibling = first_placed(spawns, row)
      assert sibling, "the top-up #{inspect(row["position"])} has no sibling of its creature"

      [_, y, _] = row["position"]
      [_, sibling_y, _] = sibling["position"]

      assert_in_delta y,
                      sibling_y,
                      @on_ground,
                      "creature #{row["creature_id"]} in world #{row["world_id"]} stands at y #{y}, " <>
                        "its sibling at y #{sibling_y}"
    end
  end

  # The rows the tool added (their basis says so), in the file's order.
  defp top_ups(spawns), do: Enum.filter(spawns, &String.contains?(&1["basis"] || "", "top-up"))

  # The first unit of the top-up's creature in its world that the file placed itself.
  defp first_placed(spawns, row) do
    Enum.find(spawns, fn other ->
      other["creature_id"] == row["creature_id"] and other["world_id"] == row["world_id"] and
        not String.contains?(other["basis"] || "", "top-up")
    end)
  end

  defp event_spawns,
    do: @spawns |> File.read!() |> Jason.decode!() |> get_in(["events", "winterfest", "spawns"])
end
