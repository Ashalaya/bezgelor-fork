defmodule BezgelorWorld.Housing.PlugShowsTest do
  @moduledoc """
  The Firework Launcher (HousingPlugItem 159) and the Large Training Grounds (272), pure (#1020): the units their
  plugs stand and the client data their scripts name. The two in a residence are in `PlugFlowTest`.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Housing, as: Data
  alias BezgelorData.Store
  alias BezgelorWorld.Housing.Plugs
  alias BezgelorWorld.Scripts.Housing.{FireworkLauncher, TrainingGrounds}

  # Spell4EffectType Proxy and UnitPropertyModifier.
  @proxy 26
  @property 11

  defp description(creature_id) do
    {:ok, creature} = Store.get_creature_full(creature_id)
    creature.description
  end

  defp proxies(spell4_id),
    do: for(%{effectType: @proxy, dataBits00: id} <- Store.get_spell4_effects(spell4_id), do: id)

  describe "the Firework Launcher" do
    test "stands its lever and its five launchers at every facing" do
      assert Data.name(Data.plug(159)) == "Firework Launcher"

      for facing <- 0..3 do
        units = Plugs.prop_unit_spawns(7, 2, 159, facing, {1456.0, -714.75, 1488.0})

        assert [%{creature_id: 56_345, entity_type: 10, display_info: 21_780, position: [x, y, z]} = lever] =
                 Enum.filter(units, &(&1.housing.kind == :firework_lever))

        assert lever.creature_id == FireworkLauncher.lever()
        # Before the lever's prop (its top is 2.5 m up at z -5.3 to -4.6), on its walkway's side.
        assert_in_delta x, 1461.1, 0.001
        assert_in_delta y, -712.75, 0.001
        assert z - 1488.0 > -4.6

        launchers = Enum.filter(units, &(&1.housing.kind == :firework_launcher))
        assert Enum.map(launchers, & &1.creature_id) == FireworkLauncher.launchers()
        assert launchers |> Enum.map(& &1.position) |> Enum.uniq() |> length() == 5
      end

      assert description(FireworkLauncher.lever()) =~ "Housing - 1x1 Fireworks - The Launcher"
      for id <- FireworkLauncher.launchers(), do: assert(description(id) =~ "Housing - 1x1 Fireworks - Launcher")
    end

    test "a show is the lever's 25 s: every launcher fires twice, in all four colours, and is out by the end" do
      {:ok, creature} = Store.get_creature_full(FireworkLauncher.lever())
      assert creature.spell4IdActivate00 == 62_912
      assert {:ok, %{cooldown: cooldown}} = Store.get(:spells, 62_912)
      assert cooldown == FireworkLauncher.show_ms()

      show = FireworkLauncher.show()
      assert show |> Enum.frequencies_by(&elem(&1, 1)) |> Enum.sort() == for(id <- Enum.sort(FireworkLauncher.launchers()), do: {id, 2})
      assert show |> Enum.map(&elem(&1, 2)) |> Enum.uniq() |> Enum.sort() == FireworkLauncher.fireworks()

      # (a firework's VisualEffects, 45464 to 45467, last 6667 ms)
      {last, _launcher, _spell} = List.last(show)
      assert last + 6_667 <= FireworkLauncher.show_ms()
    end
  end

  describe "the Large Training Grounds" do
    test "stand the computer, the SDC-AI and the workbench in the cell of facing 2 alone" do
      assert Data.name(Data.plug(272)) == "Large Training Grounds"
      assert for(facing <- [0, 1, 3], do: Plugs.prop_units(272, facing)) == [[], [], []]

      units = Plugs.prop_unit_spawns(7, 5, 272, 2, {1424.0, -714.75, 1408.0})
      at = Map.new(units, &{&1.creature_id, &1.position})
      assert map_size(at) == 3

      # The whole metres an archived fan database recorded them at on this plot, and the metre in front of the
      # computer's prop, which hides what is inside it.
      assert [cx, _, cz] = at[TrainingGrounds.computer()]
      assert trunc(cx) == 1424 and cz - 1382.0 > 2.0 and cz - 1382.0 < 3.0
      assert [ax, _, az] = at[39_274]
      assert {trunc(ax), trunc(az)} == {1432, 1385}
      assert [wx, wy, wz] = at[TrainingGrounds.workbench()]
      assert {trunc(wx), trunc(wz)} == {1431, 1420}
      # Over the table, 1.2 m high.
      assert wy > -714.75 + 1.2
    end

    test "the bars' buttons are the ones the script answers, and the two it leaves to the client" do
      set = fn id -> for index <- 0..11, {6, spell} <- [Store.action_bar_shortcut(id, index)], spell > 0, do: spell end

      assert set.(373) == [41_361, 41_362, 41_363, 41_364, 42_869]
      assert set.(419) == [45_110, 45_111, 45_112, 45_114, 45_115, 87_328]
      assert set.(1658) == [83_730, 83_738, 45_359]

      answered = Map.keys(TrainingGrounds.buttons())
      # The raid buffs and Cancel are effects of their own spells.
      assert Enum.sort(set.(373) ++ set.(419) ++ set.(1658)) -- Enum.sort(answered) == [45_359, 83_730]
      assert Enum.sort(TrainingGrounds.Buttons.__script__().ids) == Enum.sort(answered)

      {:ok, computer} = Store.get_creature_full(TrainingGrounds.computer())
      {:ok, workbench} = Store.get_creature_full(TrainingGrounds.workbench())
      assert [computer.spell4IdActivate00, workbench.spell4IdActivate00] == TrainingGrounds.bars()
    end

    test "each difficulty has its three holograms, all enemies of the players" do
      for {difficulty, rank} <- [easy: "D2", normal: "D3", hard: "D4", elite: "D5"] do
        foes = TrainingGrounds.foes(difficulty)
        assert length(foes) == 3

        for id <- foes do
          assert description(id) =~ "Housing - 1x2 Training Area - #{rank} "
          faction = BezgelorWorld.CreatureProperties.faction(id)
          for player <- [166, 167], do: assert(BezgelorWorld.Faction.disposition(faction, player) == :hostile)
        end
      end
    end

    test "each dummy is the Holo-Target of its button's tier" do
      for {button, tier} <- [
            {45_110, "Tier 2"},
            {45_111, "Tier 4"},
            {45_112, "Tier 7"},
            {45_114, "Tier 11"},
            {45_115, "Tier 12"},
            {87_328, "Tier 15"}
          ] do
        {id, pit} = TrainingGrounds.dummy(button)
        assert description(id) =~ "Target Dummy - #{tier}"
        assert pit == if(tier in ["Tier 2", "Tier 4"], do: :west, else: :east)
      end
    end

    test "the debuffs and the raid buffs are the rows of the client's own spells" do
      assert TrainingGrounds.debuffs() == proxies(83_721)
      for id <- TrainingGrounds.debuffs(), do: assert([%{effectType: @property} | _] = Store.get_spell4_effects(id))
      assert proxies(83_730) -- TrainingGrounds.raid_buffs() == []
    end
  end
end
