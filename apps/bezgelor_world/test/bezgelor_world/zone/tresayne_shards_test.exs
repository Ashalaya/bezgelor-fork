defmodule BezgelorWorld.Zone.TresayneShardsTest do
  @moduledoc """
  "Tresayne's Late Arrival" (7759, Wilderrun, the Strange Glade). Reports 673 and 2025: "The
  Eldan Energy Shards (orbs the player is meant to jump into) do not spawn", both filed in the
  glade with objective 18016 at 0/5 and 18011 at 0/3.

  Objective 18016 is a VirtualCollect (32) of the virtual item 1054 with no TargetGroup; its
  short text is "Jump through $m(creature=58900)", its full text "... to charge the
  $(creature=58867) in the Strange Glade", and its marker is WorldLocation2 44922 (radius 32),
  the marker of "Charge the Primal Capacitor" (18011) too. The Eldan Energy Shard (58900) is
  shown only to a player on the quest (prerequisiteIdVisibility 28688 names 7759), so the
  capture never saw one: it had no spawn. The three Primal Capacitors (58867) are captured on
  that marker.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Zone.{Creatures, Instance}

  @wilderrun 22
  @shard 58_900
  # WorldLocation2 44922 and its radius.
  @marker {[1440.6604, -685.333496, -3464.509766], 32.0}
  # Where the players of reports 673 and 2025 stood.
  @reporters [[1421.0, -682.7, -3469.2], [1481.8, -671.5, -3564.1]]

  defp dist(a, b),
    do: a |> Enum.zip(b) |> Enum.map(fn {x, y} -> (x - y) ** 2 end) |> Enum.sum() |> :math.sqrt()

  test "reports 673, 2025: five Eldan Energy Shards stand on the objective's marker in the Strange Glade" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@wilderrun)
    shards = for d <- defs, d.creature_id == @shard, do: d.position
    {center, radius} = @marker

    assert length(shards) >= 5, "#{length(shards)} Eldan Energy Shards in Wilderrun"

    for p <- shards,
        do: assert(dist(p, center) <= radius, "a shard off the marker: #{inspect(p)}")

    assert Enum.any?(shards, &(dist(&1, hd(@reporters)) < 40.0))
  end

  test "the shard is a unit the player passes through" do
    assert ObjectiveRules.pass_through_text?(18_016)
    assert ObjectiveRules.pass_through_unit?(@shard)
    # The capacitor is pressed (it has an activation prompt), not passed through.
    refute ObjectiveRules.pass_through_unit?(58_867)
  end

  describe "jumping through a shard" do
    setup do
      id = 70_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      # Quest 7759 accepted, "Restore power to the Caretaker" (14247) done: 18016 at 0/5,
      # 18011 at 0/3, as in both reports.
      MemoryStore.save_quest(id, %{
        id: 7759,
        state: 1,
        flags: 2,
        objectives: [1, 0, 0],
        reset: nil
      })

      zone =
        start_zone(
          world_id: @wilderrun,
          instance_id: 800_000 + System.unique_integer([:positive])
        )

      {:ok, id: id, zone: zone}
    end

    defp objectives(id),
      do: (id |> MemoryStore.dump() |> get_in([:quests, 7759]) || %{})[:objectives]

    test "moving through a shard counts one of five; the same shard never twice", %{
      id: id,
      zone: zone
    } do
      {center, _radius} = @marker
      [x, y, z] = center
      assert [shard | _] = creatures_of(zone, @shard, {x, y, z}, 40.0)
      {sx, sy, sz} = shard.entity.position
      far = {sx + 60.0, sy, sz}

      guid =
        enter(zone, connection(), id: id, position: far, character: [level: 37], health: 5_000)

      collect_packets(200)

      Instance.player_moved(zone, guid, far, nil)
      _ = Instance.info(zone)
      assert objectives(id) == [1, 0, 0]

      Instance.player_moved(zone, guid, {sx + 0.5, sy + 1.0, sz}, nil)
      _ = Instance.info(zone)
      assert objectives(id) == [1, 1, 0], "jumping through an Eldan Energy Shard did not count"

      Instance.player_moved(zone, guid, far, nil)
      Instance.player_moved(zone, guid, {sx + 0.5, sy + 1.0, sz}, nil)
      _ = Instance.info(zone)
      assert objectives(id) == [1, 1, 0]
    end
  end
end
