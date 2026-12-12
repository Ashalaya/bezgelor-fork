defmodule BezgelorWorld.CollectChallengeByNameTest do
  @moduledoc """
  Reports 1021, 1466, 1697, 1745 (1.1.2 to 1.1.4, target 54220): the Grimvoid Shipping Manifests of the "Grim Cargo"
  challenge (1047) do not count ("collecting these manifests does not progress the associated challenge").
  Production since 12-01: 1047 activated 57 times, never completed; the manifests were used 96 times, none counted.

  1047 is a Collect challenge (type 5) of virtual item 970 "Grimvoid Shipping Manifest" with no reward pane, so the
  server counted nothing for it (`BezgelorWorld.Challenge`: "11 have no pane and are not counted"). Client data: the
  only collectable (Creature2 creation type 8) whose name is the virtual item's is Creature2 54220 "Grimvoid Shipping
  Manifest" (activate text "Collecting Shipping Manifest"), spawned 17 times in the challenge's area. The same rule
  gives Scrap Yard (80, "Eldan Scrap": 18441 "Challenge: Scrap Yard - Eldan Scrap - CH80") and Roan Skulls (576,
  "Roan Skull": 36293), which also never completed (50 and 3 activations).
  """
  use ExUnit.Case, async: false

  alias BezgelorProtocol.Packets.World.ServerChallengeUpdate
  alias BezgelorWorld.Challenge

  @grim_cargo 1047
  @manifest 54_220

  setup do
    on_exit(fn -> Application.delete_env(:bezgelor_world, :challenge_collect_by_name) end)
    :ok
  end

  defp started(id) do
    {s, _} = Challenge.unlock(%Challenge{}, id, 0)
    {s, _} = Challenge.activate(s, id, 0, %{force: true})
    s
  end

  defp updates(out),
    do: for({:send, %ServerChallengeUpdate{challenges: cs}} <- out, c <- cs, do: c)

  test "reports 1021, 1466, 1697, 1745: using a Grimvoid Shipping Manifest counts for Grim Cargo" do
    assert %{type: 5, reward_pane: 0, target: 970} = Challenge.info(@grim_cargo)
    s = started(@grim_cargo)
    use = {:activate, @manifest, Challenge.creature_groups(@manifest)}

    {s, out} = Challenge.event(s, use, 1_000, %{})
    assert [%{current_count: 1}] = updates(out)
    assert s.active[@grim_cargo].count == 1
  end

  test "the same rule counts Scrap Yard's Eldan Scrap and Roan Skulls' skulls" do
    for {challenge, unit} <- [{80, 18_441}, {576, 36_293}] do
      s = started(challenge)
      {s, _} = Challenge.event(s, {:activate, unit, Challenge.creature_groups(unit)}, 1_000, %{})
      assert s.active[challenge].count == 1, "challenge #{challenge}"
    end
  end

  test "control: another unit, or a kill of the manifest, does not count; Eldan Artifact (996, many) stays uncounted" do
    s = started(@grim_cargo)

    {s, _} =
      Challenge.event(s, {:activate, 26_257, Challenge.creature_groups(26_257)}, 1_000, %{})

    {s, _} =
      Challenge.event(s, {:kill, @manifest, Challenge.creature_groups(@manifest)}, 1_001, %{})

    assert s.active[@grim_cargo].count == 0

    # 996's virtual item "Eldan Artifact" names many collectables: no single one is taken.
    s = started(996)

    {s, _} =
      Challenge.event(s, {:activate, 26_257, Challenge.creature_groups(26_257)}, 1_000, %{})

    assert s.active[996].count == 0
  end

  test "the switch: challenge_collect_by_name false counts nothing for Grim Cargo" do
    Application.put_env(:bezgelor_world, :challenge_collect_by_name, false)
    s = started(@grim_cargo)

    {s, _} =
      Challenge.event(s, {:activate, @manifest, Challenge.creature_groups(@manifest)}, 1_000, %{})

    assert s.active[@grim_cargo].count == 0
  end
end
