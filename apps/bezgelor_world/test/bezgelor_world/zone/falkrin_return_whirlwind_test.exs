defmodule BezgelorWorld.Zone.FalkrinReturnWhirlwindTest do
  @moduledoc """
  Report 1424 (zone 587 Bloodtalon Perch, "Whirlwind doesn't work") and bez-917i (a Discord report: after killing
  Bride Vultura in her nest, "the whirlwind teleporter that should take the player back does nothing", Secrets of
  the Falkrin 5515 complete, to hand in to Clanlord Makaza); issue 510.

  The way up is step 8197 "Use the whirlwind to get to Bride Vultura's nest" (objective_teleports.json, 1.1.0): the
  step is credited at the tower marker (WorldLocation2 17720), beside the Teleport Whirlwind (Creature2 25652) there,
  and carries the player to the nest marker 19137. The same unit is captured a second time at the nest's edge
  (-4337.4, -721.9, -1932.4), 82 m from Bride Vultura (24007): the whirlwind down. Neither spawn has an activate
  spell, and nothing moved a player who stepped into the one at the nest.

  The client names the trip down: Spell4 36442 "Q5515 - Teleport to Ground" has a Teleport effect (type 0x41) to
  WorldLocation2 19143, on the ground 39 m from the tower marker (its pair, 36441 "Q5515 - Teleport to Cliff",
  teleports to 17723, 18 m from the nest's whirlwind). The whirlwind at the nest carries the player there, and is
  on by default.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Teleport
  alias BezgelorWorld.{ObjectiveTeleports, Teleporters}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  # The second captured spawn of the Teleport Whirlwind (Creature2 25652), at the nest.
  @nest_whirlwind {-4337.4, -721.8569, -1932.383}
  # On the nest, 10 m from it, the way a player walks to it from Bride Vultura.
  @nest_beside {-4327.4, -723.0, -1932.4}
  # The first spawn, at Bloodtalon Tower (where step 8197 starts).
  @tower_whirlwind {-4473.309, -818.6372, -1946.535}

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    # Bride Vultura killed: Secrets of the Falkrin achieved, to hand in at Tall Rock Point.
    MemoryStore.save_quest(id, %{id: 5515, state: 2, flags: 2, objectives: [1, 1, 1], reset: nil})
    {:ok, id: id}
  end

  test "the whirlwind down is on by default" do
    assert Enum.any?(Teleporters.live(22), &(&1.id == "cr25652-nest:down"))
    # Control: the other pads of the world are on by default.
    assert Enum.any?(Teleporters.for_world(22), &(&1.id == "wl25080-wl25081:in"))
  end

  test "the landing is the client's own: Spell4 36442 'Teleport to Ground' teleports to the record's marker" do
    down = Teleporters.get("cr25652-nest:down")

    assert [19_143] ==
             for(
               e <- BezgelorData.Store.get_spell4_effects(36_442),
               Map.get(e, :effectType) == 0x41,
               do: Map.get(e, :dataBits00)
             )

    assert down.to_marker == 19_143
  end

  test "stepping into the whirlwind at Bride Vultura's nest carries the player down to the ground",
       %{id: id} do
    zone = start_zone(world_id: 22, instance_id: 840_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(),
        id: id,
        position: @nest_beside,
        character: [level: 9],
        health: 10_000
      )

    collect_packets(200)

    Instance.player_moved(zone, guid, offset(@nest_beside, 2.0), nil)
    _ = Instance.info(zone)
    refute_received {:teleport_to, _}

    Instance.player_moved(zone, guid, @nest_whirlwind, nil)

    assert_receive {:teleport_to, location}, 3_000
    assert {:ok, ground} = Teleport.world_location(19_143)
    assert location.world_id == 22
    # (the record keeps the marker to 3 decimals, as the generator writes its arrivals)
    {x, y, z} = location.position
    {tx, ty, tz} = ground.position
    assert abs(x - tx) < 0.01 and abs(y - ty) < 0.01 and abs(z - tz) < 0.01
  end

  test "the whirlwind down is one way, and the tower's whirlwind is still no pad" do
    down = Teleporters.get("cr25652-nest:down")
    assert down, "no teleporter at the nest's Teleport Whirlwind"
    assert down.reverse == nil and down.one_way =~ "8197"
    assert down.provenance == "derived" and down.rule == "designed"
    assert 5515 in down.quests

    pads = Teleporters.for_world(22)
    {nil, state} = Teleporters.step(pads, @nest_beside, nil)
    assert {%{id: "cr25652-nest:down"}, _} = Teleporters.step(pads, @nest_whirlwind, state)

    # Arriving on the ground fires nothing: the way up stays the step's move.
    assert Teleporters.inside(pads, down.to.position) == []
    assert Teleporters.inside(pads, @tower_whirlwind) == []
  end

  test "config :teleporters_off switches the whirlwind down off alone" do
    Application.put_env(:bezgelor_world, :teleporters_off, ["cr25652-nest:down"])
    on_exit(fn -> Application.delete_env(:bezgelor_world, :teleporters_off) end)

    pads = Teleporters.for_world(22)
    refute Enum.any?(pads, &(&1.id == "cr25652-nest:down"))
    # Control: the other pads of the world stay.
    assert Enum.any?(pads, &(&1.id == "wl25080-wl25081:in"))
  end

  # Control: the way up (step 8197, 1.1.0) is unchanged: it carries the player to the nest marker 19137.
  test "the way up still lands at the nest" do
    assert {:ok, nest} = Teleport.world_location(19_137)
    log = %{quests: %{5515 => %{state: 1, objectives: [1, 0, 0]}}}
    new = %{quests: %{5515 => %{state: 1, objectives: [1, 1, 0]}}}
    assert [%{objective: 8197, to: %{position: at}}] = ObjectiveTeleports.completed(log, new)
    assert at == nest.position
  end

  defp offset({x, y, z}, d), do: {x + d, y, z}
end
