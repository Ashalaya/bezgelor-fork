defmodule BezgelorWorld.Housing.PlugChallengesTest do
  @moduledoc """
  The challenges of housing plugs (GitHub #1020): every residence unlocked all of them, plug or
  not, since their area is the Housing zone; none could start or count, since nothing stood on the
  plot. A plug's challenge now belongs to its plug (the client's tooltips and locations), is
  unlocked and kept on the plot holding the plug, and its units stand where the plug's scenery is.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Housing.PlugChallenges
  alias BezgelorWorld.Scripts.Housing.{GoldGrab, RiderOnTheStorm}

  @gold_grab 963
  @hooch 649
  @prospector 283
  @moonshiner 261

  # Plot 6 of the residence property (35): WorldSocket 1852, 32 m by 64 m along z.
  @plot_six_socket 1852

  describe "which plug a challenge belongs to" do
    test "the plug's tooltip quotes it, else the plug's name is its location" do
      assert PlugChallenges.plug(@gold_grab) == @prospector
      assert PlugChallenges.plug(@hooch) == @moonshiner
      assert PlugChallenges.challenges(@prospector) == [@gold_grab]
      # Blasted Landscape has one for each faction.
      assert PlugChallenges.challenges(313) == [985, 987]

      # The Trench Battlefields by location: "Dominion Trench Battlefield", "Exile Trench Battlefield".
      assert PlugChallenges.plug(746) == 365
      assert PlugChallenges.plug(978) == 371
    end

    test "29 Housing challenges have a plug; the three no plug names have none" do
      housing =
        for c <- BezgelorData.Store.list(:challenges), PlugChallenges.housing?(c), do: c.id

      linked = Enum.filter(housing, &PlugChallenges.plug/1)

      assert length(linked) == 29
      for id <- [1114, 1117, 1137], do: assert(PlugChallenges.plug(id) == nil)
      assert Challenge.info(@gold_grab).plug == @prospector
    end
  end

  describe "where a plug's challenge is unlocked and kept" do
    test "not by its zone: entering a residence unlocks none of them" do
      refute Enum.any?(
               Challenge.area_index() |> Map.values() |> List.flatten(),
               &PlugChallenges.plug/1
             )

      {s, _out} = Challenge.zones_entered(%Challenge{}, [1136, PlugChallenges.housing_zone()], 0)
      refute Map.get(s.records, @gold_grab, %{unlocked: false}).unlocked
      refute Map.get(s.records, @hooch, %{unlocked: false}).unlocked
    end

    test "on the plot of its plug: unlocked there, in its area only there" do
      {s, out} = Challenge.plots_entered(%Challenge{}, MapSet.new([@gold_grab]), 0)
      assert s.records[@gold_grab].unlocked
      assert Enum.any?(out, &match?({:save, @gold_grab, _}, &1))

      info = Challenge.info(@gold_grab)

      assert Challenge.in_area?(info, %{zones: [1136, 1630], plug_areas: MapSet.new([@gold_grab])})

      refute Challenge.in_area?(info, %{zones: [1136, 1630], plug_areas: MapSet.new()})
      refute Challenge.in_area?(info, %{zones: [1136, 1630], plug_areas: MapSet.new([@hooch])})
    end

    test "walking off the plot warns, then fails it" do
      {s, _} = Challenge.plots_entered(%Challenge{}, [@gold_grab], 0)
      on = %{zones: [1136, 1630], plug_areas: MapSet.new([@gold_grab])}
      off = %{on | plug_areas: MapSet.new()}

      {s, _} = Challenge.activate(s, @gold_grab, 1_000, on)
      assert Challenge.active?(s, @gold_grab)

      {s, out} = Challenge.tick(s, 2_000, off)
      assert Enum.any?(out, &match?({:send, %{result: :left_area_warning}}, &1))

      {s, _} = Challenge.tick(s, 2_000 + Challenge.times().area_fail_ms, off)
      refute Challenge.active?(s, @gold_grab)
    end

    test "it does not start off its plot" do
      {s, _} = Challenge.plots_entered(%Challenge{}, [@gold_grab], 0)

      {s, _} =
        Challenge.activate(s, @gold_grab, 1_000, %{zones: [1136, 1630], plug_areas: MapSet.new()})

      refute Challenge.active?(s, @gold_grab)
    end
  end

  describe "the Prospector Plot's units" do
    test "the Mine Spots' explosions stay on the plot, which they cover" do
      area = PlugChallenges.area(@plot_six_socket)

      spots =
        for %{creature_id: 45_802, offset: o} <- PlugChallenges.layout(1924),
            do: PlugChallenges.place(o, area)

      assert length(spots) == 2

      explosions = GoldGrab.explosions()
      assert length(explosions) == 20

      circles =
        for {x, y, z} <- spots,
            spell <- explosions,
            [td | _] = BezgelorData.Store.get_spell4_telegraphs(spell) do
          {BezgelorCore.Telegraph.new(td, {x, y, z}, 0.0).position, td.param00}
        end

      for {{x, _, z}, radius} <- circles do
        assert x - radius >= area.x_min - PlugChallenges.margin() and
                 x + radius <= area.x_max + PlugChallenges.margin()

        assert z - radius >= area.z_min - PlugChallenges.margin() and
                 z + radius <= area.z_max + PlugChallenges.margin()
      end

      # Both halves of the plot are blasted.
      mid = (area.z_min + area.z_max) / 2
      assert Enum.any?(circles, fn {{_, _, z}, _} -> z < mid - 10 end)
      assert Enum.any?(circles, fn {{_, _, z}, _} -> z > mid + 10 end)
    end
  end

  describe "the Whirlwind's launch" do
    test "Dust Devil Swoop's kind 11 row, a 40 m arc, doubled by its GravityMultiplier, is the launch's height" do
      rows = BezgelorData.Store.get_spell4_effects(RiderOnTheStorm.swoop())
      assert %{dataBits06: arc} = Enum.find(rows, &(&1.effectType == 3 and &1.dataBits00 == 11))

      assert %{dataBits02: gravity} =
               Enum.find(rows, &(&1.effectType == 11 and &1.dataBits00 == 130))

      assert float(arc) / float(gravity) == RiderOnTheStorm.launch_apex()
    end
  end

  defp float(bits) do
    <<value::float-32>> = <<bits::32>>
    value
  end
end

defmodule BezgelorWorld.Housing.PlugChallengesPlaceTest do
  @moduledoc "Placing a plug's challenge units on a plot, and the Moonshiner's brew order (no client tables)."
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorWorld.Housing.PlugChallenges
  alias BezgelorWorld.Scripts.Housing.{BathtubHooch, GroundingTheStorm, RiderOnTheStorm}

  @plot_six_socket 1852
  @spigot 39_144
  @bucket 48_559
  @still 39_158
  @oven 48_562
  @gauge 48_563

  test "a unit stands at the plot's centre and ground plus its offset" do
    area = PlugChallenges.area(@plot_six_socket)
    assert %{x_min: x0, z_min: z0, x_max: x1, z_max: z1, y: y} = area
    assert x1 - x0 == 32.0 and z1 - z0 == 64.0
    assert PlugChallenges.upright?(area)

    assert PlugChallenges.place({6.0, -1.2, 4.0}, area) ==
             {(x0 + x1) / 2 + 6.0, y - 1.2, (z0 + z1) / 2 + 4.0}
  end

  test "the area is the plot's rectangle and its margin, at any height" do
    area = %{x_min: 0.0, z_min: 0.0, x_max: 32.0, z_max: 64.0, y: 10.0}
    m = PlugChallenges.margin()

    assert PlugChallenges.inside?(area, {16.0, -500.0, 32.0})
    assert PlugChallenges.inside?(area, {-m, 10.0, 64.0 + m})
    refute PlugChallenges.inside?(area, {-m - 0.1, 10.0, 32.0})
    refute PlugChallenges.inside?(area, {16.0, 10.0, 64.0 + m + 0.1})
    refute PlugChallenges.inside?(nil, {16.0, 10.0, 32.0})
  end

  test "every unit of a layout stands on its plot" do
    area = PlugChallenges.area(@plot_six_socket)

    for world <- PlugChallenges.layout_worlds(), unit <- PlugChallenges.layout(world) do
      assert PlugChallenges.inside?(area, PlugChallenges.place(unit.offset, area)),
             "#{world}: #{inspect(unit)}"
    end
  end

  # Heights (m over the ground) of looks 200 ms apart, from a player in the vat in the client.
  defp stomps(heights) do
    {_foot, n} =
      Enum.reduce(heights, {nil, 0}, fn y, {foot, n} ->
        {foot, stomped?} = BathtubHooch.step(foot, y)
        {foot, if(stomped?, do: n + 1, else: n)}
      end)

    n
  end

  describe "the brew" do
    test "a jump is a fast rise, counted when the player comes down" do
      # Two jumps on the spot, then two from clump to clump.
      assert stomps([1.18, 1.18, 2.27, 3.26, 3.10, 1.57]) == 1
      assert stomps([1.15, 2.66, 3.09, 2.66, 0.91, 1.61, 3.01, 3.07, 1.91]) == 2
      assert stomps([0.56, 1.31, 1.37, 0.75, 0.86, 1.84, 1.69, 0.22]) == 2
      # Dropping into the vat counts nothing.
      assert stomps([4.0, 2.5, 1.0, 1.0]) == 0
    end

    test "a jump counts wherever it lands: the grapes are clumps at different heights" do
      # From a low clump onto a higher one, and from there down to a low one.
      assert stomps([0.49, 1.51, 1.86, 1.27]) == 1
      assert stomps([2.0, 2.74, 2.91, 2.35, 0.56]) == 1
    end

    test "walking over the clumps is no jump" do
      # Up and down the grapes, in the client: two of these counted under a rule of height alone.
      assert stomps([0.53, 1.01, 1.13, 0.86, 1.03, 1.48, 1.03, 0.84, 1.23, 0.93, 0.95, 1.03]) == 0

      assert stomps([
               0.21,
               0.19,
               -0.02,
               0.58,
               0.41,
               0.80,
               0.75,
               0.81,
               0.58,
               1.0,
               0.9,
               0.98,
               0.73,
               0.79,
               0.68,
               0.29
             ]) == 0
    end

    test "a rise that does not come down soon was a climb, not a jump" do
      {foot, false} = BathtubHooch.step(nil, 1.0)
      {foot, false} = BathtubHooch.step(foot, 1.0 + BathtubHooch.take_off_rise())
      assert foot.air
      looks = div(BathtubHooch.max_air_ms(), BathtubHooch.watch_ms())

      {foot, false} =
        Enum.reduce(1..looks, {foot, false}, fn _, {foot, false} ->
          BathtubHooch.step(foot, 1.7)
        end)

      refute foot.air
      {_foot, false} = BathtubHooch.step(foot, 1.0)
    end

    test "spigot at 20, bucket at 21, the still at 22, then the prompted unit to 27" do
      assert BathtubHooch.turn(20, @spigot, nil) == {:ok, nil}
      assert BathtubHooch.turn(21, @bucket, nil) == {:ok, nil}
      assert {:ok, first} = BathtubHooch.turn(22, @still, nil)
      assert first in [@still, @oven, @gauge]

      for n <- 23..25 do
        assert {:ok, next} = BathtubHooch.turn(n, @oven, @oven)
        assert next in BathtubHooch.prompted()
      end

      assert BathtubHooch.turn(26, @gauge, @gauge) == {:ok, nil}
    end

    test "a unit out of turn does nothing" do
      assert BathtubHooch.turn(19, @spigot, nil) == :no
      assert BathtubHooch.turn(20, @bucket, nil) == :no
      assert BathtubHooch.turn(21, @still, nil) == :no
      assert BathtubHooch.turn(23, @oven, @gauge) == :no
      assert BathtubHooch.turn(27, @still, @still) == :no
    end

    test "the Datachron says what to do next" do
      assert BathtubHooch.after_text(@spigot) == 360_816
      assert BathtubHooch.after_text(@bucket) == 441_820
      assert BathtubHooch.prompt_text(@oven) == 441_821
      assert BathtubHooch.prompt_text(@gauge) == 441_846
      assert BathtubHooch.prompt_text(@still) == 441_850
    end

    test "a unit used out of turn has the Datachron say again the step it waits for" do
      # Before the Spigot there is nothing to say; then the bucket, the still, the prompted unit.
      assert BathtubHooch.waiting_text(20, nil) == nil
      assert BathtubHooch.waiting_text(21, nil) == 360_816
      assert BathtubHooch.waiting_text(22, nil) == 441_820
      assert BathtubHooch.waiting_text(23, @gauge) == 441_846
      assert BathtubHooch.waiting_text(26, @still) == 441_850
      assert BathtubHooch.waiting_text(27, @oven) == nil
    end

    test "each line names the unit to use next, which says it" do
      assert BathtubHooch.waiting(21, nil) == {360_816, @bucket}
      assert BathtubHooch.waiting(22, nil) == {441_820, @still}
      assert BathtubHooch.waiting(23, @oven) == {441_821, @oven}
      assert BathtubHooch.waiting(26, @gauge) == {441_846, @gauge}
      assert BathtubHooch.waiting(20, nil) == nil
      assert BathtubHooch.waiting(27, nil) == nil
    end
  end

  describe "the Whirlwind and the Weather Control Station" do
    # Plot 2 of the residence, a 1x1 plot (32 m by 32 m).
    @one_by_one_socket 1161

    test "their units stand on a 1x1 plot" do
      area = PlugChallenges.area(@one_by_one_socket)
      assert area.x_max - area.x_min == 32.0 and area.z_max - area.z_min == 32.0

      for world <- [1786, 1950], unit <- PlugChallenges.layout(world) do
        assert PlugChallenges.inside?(area, PlugChallenges.place(unit.offset, area)),
               "#{world}: #{inspect(unit)}"
      end
    end

    test "the funnel's launch throws a player above it and above every crystal, which hang around its upper part" do
      [{37_662, foot} | crystals] =
        for u <- PlugChallenges.layout(1786), do: {u.creature_id, u.offset}

      assert foot == {0.0, 0.0, 0.0}

      assert length(crystals) == 24
      assert Enum.all?(crystals, &match?({37_718, _}, &1))

      # Dust Devil Swoop's launch clears the funnel (its height from the spell's rows:
      # BezgelorWorld.Housing.PlugChallengesTest, which has the client tables).
      assert RiderOnTheStorm.launch_apex() > RiderOnTheStorm.funnel_height()

      for {_, {dx, dy, dz}} <- crystals do
        drawn = dy + RiderOnTheStorm.crystal_height()
        assert drawn > RiderOnTheStorm.funnel_height() / 3
        assert drawn + RiderOnTheStorm.crystal_range() < RiderOnTheStorm.launch_apex()
        # Out of the launch's 5 m circle.
        assert :math.sqrt(dx * dx + dz * dz) > 5.0
      end

      # 18 to take in a minute: more than that hang there.
      assert length(Enum.uniq(crystals)) > 18
    end

    test "a crystal is touched at its model, above its unit, and on the way through" do
      binding = BezgelorWorld.Scripts.Housing.AirInfusedCrystal.__script__()
      assert binding.range == RiderOnTheStorm.crystal_range()
      assert binding.range_height == RiderOnTheStorm.crystal_height()
      assert binding.sweep
    end

    test "the sixth strike in a row overloads the container" do
      results =
        Enum.map_reduce(1..6, 0, fn _, n ->
          case GroundingTheStorm.struck(n) do
            {:ok, m} -> {{:ok, m}, m}
            :overload -> {:overload, 0}
          end
        end)
        |> elem(0)

      assert results == [{:ok, 1}, {:ok, 2}, {:ok, 3}, {:ok, 4}, {:ok, 5}, :overload]
      assert GroundingTheStorm.overload() == 6
    end

    test "the strike is the 3 s one, then the faster 2 s one in the second minute" do
      assert GroundingTheStorm.strike_spell(0) == {42_764, 3_000}
      assert GroundingTheStorm.strike_spell(59_999) == {42_764, 3_000}
      assert GroundingTheStorm.strike_spell(60_000) == {42_778, 2_000}
    end

    test "an overload throws a player away from the container, onto the plot's ground" do
      area = PlugChallenges.area(@one_by_one_socket)
      [%{offset: offset} | _] = PlugChallenges.layout(1950)
      {cx, cy, cz} = container = PlugChallenges.place(offset, area)

      for {dx, dz} <- [{1.5, 0.0}, {-1.0, 1.0}, {0.0, -2.0}, {0.0, 0.0}] do
        {x, y, z} = GroundingTheStorm.thrown_to(container, {cx + dx, cy - 1.0, cz + dz}, area)
        assert y == area.y
        assert x >= area.x_min + 1.0 and x <= area.x_max - 1.0
        assert z >= area.z_min + 1.0 and z <= area.z_max - 1.0
        # Away from the container, on the player's side of it.
        assert (x - cx) * dx + (z - cz) * dz >= 0.0
        assert :math.sqrt((x - cx) * (x - cx) + (z - cz) * (z - cz)) >= 8.0
      end
    end
  end
end
