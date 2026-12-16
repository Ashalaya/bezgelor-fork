defmodule BezgelorWorld.Progress.ReputationOverridesTest do
  @moduledoc """
  Killing the Coldburrow Xenobreeder (Creature2 36884) makes the Coldburrow Skeech (Faction2 463)
  yellow to every credited player for good (a community tester, 2026-12-11, from retail).
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerReputationOverrideAdd
  alias BezgelorWorld.Progress.{Engine, ReputationOverrides}

  @now ~U[2026-12-11 12:00:00Z]
  @xenobreeder 36_884
  @skeech 463

  defp state do
    Engine.new(
      1,
      "Tester",
      %{level: 6, race: 1, class: 1, faction_id: 167, active_path: 0, world_id: 426},
      %{achievements: [], titles: [], active_title: 0, reputations: %{}}
    )
  end

  test "the kill sets a Neutral standing with the Coldburrow Skeech, saved and told to the zone" do
    {s, effects} = Engine.handle(state(), {:kill, @xenobreeder, @skeech}, @now)
    assert s.reputation[@skeech] == 0.0
    assert {:save_reputation, @skeech, 0.0} in effects
    assert {:zone_reputation, @skeech, 0.0} in effects
    assert Enum.any?(effects, &match?({:send, %BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow{text_id: 116_109}}, &1))
  end

  test "a second kill changes nothing, other kills set nothing" do
    {s, _} = Engine.handle(state(), {:kill, @xenobreeder, @skeech}, @now)
    {_, again} = Engine.handle(s, {:kill, @xenobreeder, @skeech}, @now)
    refute Enum.any?(again, &match?({:save_reputation, @skeech, _}, &1))

    {s2, _} = Engine.handle(state(), {:kill, 15_728, @skeech}, @now)
    refute Map.has_key?(s2.reputation, @skeech)
  end

  test "the zone's packets carry the standing for the player's own unit" do
    assert [%ServerReputationOverrideAdd{unit_id: 77, faction_id: @skeech, value: 0.0}] =
             ReputationOverrides.packets(77, %{@skeech => 0.0, 166 => 500.0})

    assert ReputationOverrides.packets(77, %{}) == []
  end

  test "the packet is 78 bits: unit 32, faction 14, float 32" do
    {:ok, w} =
      ServerReputationOverrideAdd.write(
        %ServerReputationOverrideAdd{unit_id: 1, faction_id: @skeech, value: 0.0},
        PacketWriter.new()
      )

    assert byte_size(PacketWriter.to_binary(w)) == 10
  end

  test "the standing keeps a Coldburrow Skeech from starting a fight, nothing else" do
    assert ReputationOverrides.peaceful?(%{@skeech => 0.0}, @skeech)
    refute ReputationOverrides.peaceful?(%{}, @skeech)
    refute ReputationOverrides.peaceful?(%{@skeech => -9_000.0}, @skeech)
    refute ReputationOverrides.peaceful?(%{@skeech => 0.0}, 166)
  end
end
