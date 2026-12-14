defmodule BezgelorWorld.Shiphand.InfestationTest do
  @moduledoc """
  Infestation in a real zone instance (ScriptCase), every packet checked by the client oracle when it is available: the
  vents, the hull breaches, the lumbering parasites, the medical supplies, the medical bay, the attack on it and the Cyclopean
  Parasite; the event ends when every main objective has succeeded (no objective carries the completes-the-event flag).
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorWorld.Scripts.Infestation

  @event 95

  defp zone, do: shiphand_zone(Infestation, Infestation.Event, @event)

  test "from the Blue Sparrow's vents to the Cyclopean Parasite: gold when every optional objective is done" do
    zone = zone()
    player = enter_sturdy(zone, connection(), position: wl(49_654), id: 7_701)
    flush()

    assert eventually(fn -> event(zone, @event) end, 3_000)
    for id <- [1005, 228, 1006, 231, 4699, 4703], do: assert(%{status: :active} = objective(zone, @event, id))
    assert %{status: :inactive} = objective(zone, @event, 1007)

    # The vents on the Blue Sparrow, then the airlock: everyone at the end of the ship.
    advance(zone, @event, 228, 3)
    await_status(zone, @event, 228, :succeeded)
    move(zone, player, wl(33_174))
    await_status(zone, @event, 1005, :succeeded)

    # The hull breaches (phase 1) and the shiphands they trapped.
    await_status(zone, @event, 1007, :active)
    assert eventually(fn -> count_of(zone, 36_844) == 6 and count_of(zone, 36_852) == 3 end, 10_000)
    advance(zone, @event, 1007, 6)
    await_status(zone, @event, 1007, :succeeded)
    advance(zone, @event, 1006)

    # The cargo bay's Lumbering Parasites (phase 2): killing them counts.
    await_status(zone, @event, 229, :active)
    assert eventually(fn -> count_of(zone, 22_669) == 4 end, 10_000)
    kill_all(zone, [22_669])
    await_status(zone, @event, 229, :succeeded)

    # The medical supplies (phase 3), the contaminated shiphands.
    await_status(zone, @event, 230, :active)
    assert eventually(fn -> count_of(zone, 22_489) == 1 and count_of(zone, 23_837) == 4 end, 10_000)
    advance(zone, @event, 230)
    advance(zone, @event, 231, 4)

    # The medical bay is found by arriving in it (phase 4), and attacked (phase 5): a Lashing Terror stands in on normal.
    await_status(zone, @event, 1438, :active)
    move(zone, player, wl(16_400))
    await_status(zone, @event, 1438, :succeeded)
    await_status(zone, @event, 4698, :active)
    assert eventually(fn -> count_of(zone, 53_820) >= 3 end, 10_000)
    kill_all(zone, [53_820])
    await_status(zone, @event, 4698, :succeeded)

    # The Cyclopean Parasite (phase 6) ends the mission.
    await_status(zone, @event, 1500, :active)
    assert eventually(fn -> count_of(zone, 26_833) == 1 end, 10_000)
    advance(zone, @event, 4699, 6)
    kill_all(zone, [26_833])
    assert eventually(fn -> match?(%{status: :success}, event(zone, @event)) end, 10_000)
    assert event(zone, @event).medals == %{7_701 => 3}
    assert_action(zone, {:match, :finish, :success})
    assert_packets_accepted()
  end

  test "a failed mission is reported as a failure" do
    zone = zone()
    enter_sturdy(zone, connection(), position: wl(49_654), id: 7_701)
    flush()
    assert eventually(fn -> event(zone, @event) end, 3_000)
    assert :ok = activity(zone, {:stop, @event, :failure})
    assert_action(zone, {:match, :finish, :failure})
  end

  defp map_hook(zone, hook, args), do: trigger(zone, "Infestation", hook, args)

  defp contaminations(zone, player), do: Enum.count(actions(zone), &match?({_, {:apply_aura, ^player, 42_376}}, &1))

  describe "Level 2: what else the mission does" do
    test "an open vent contaminates whoever stands by it, until the three are closed" do
      zone = zone()
      player = enter_sturdy(zone, connection(), position: wl(33_178), id: 7_701)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)

      map_hook(zone, :on_timer, [{:wave, "none"}, nil])
      map_hook(zone, :on_timer, [{:aura, "fumes"}, nil])
      assert eventually(fn -> contaminations(zone, player) == 1 end, 3_000)

      # out of reach of the vents: nothing
      move(zone, player, wl(33_174))
      map_hook(zone, :on_timer, [{:aura, "fumes"}, nil])
      Process.sleep(200)
      assert contaminations(zone, player) == 1

      move(zone, player, wl(33_178))
      advance(zone, @event, 228, 3)
      await_status(zone, @event, 228, :succeeded)
      map_hook(zone, :on_timer, [{:aura, "fumes"}, nil])
      Process.sleep(200)
      assert contaminations(zone, player) == 1, "closed: no more"
    end

    test "closing a vent brings a few Virulent Parasites out of it, once" do
      # World 1232 as an instance: its document's phase 0, the three vents among it, stands from the start.
      zone =
        start_zone(
          world_id: 1232,
          instance_id: 900_000 + System.unique_integer([:positive]),
          scripts: [{:map, :all, Infestation, nil}, {:public_event, [@event], Infestation.Event, nil}],
          instance: %{kind: :expedition, owner: nil, difficulty: 0, defeated: []}
        )

      at = wl(33_178)
      player = enter_sturdy(zone, connection(), position: at, id: 7_701)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)
      assert [%{entity: %{guid: vent}}] = creatures_of(zone, 22_493, at, 3.0)
      out = fn -> length(creatures_of(zone, 22_670, at, 12.0)) end
      assert out.() == 0

      # ClientActivateUnitCast: "Closing Vent" (Spell4 42366) is a 4 s cast; the vent counts when it succeeds.
      Instance.activate_unit(zone, player, vent, :cast, 1)
      assert eventually(fn -> match?(%{count: 1}, objective(zone, @event, 228)) end, 8_000)
      assert eventually(fn -> out.() == 3 end, 3_000), "no parasites came out of the closed vent"

      # The same vent used again brings no more.
      Instance.activate_unit(zone, player, vent, :cast, 1)
      Process.sleep(5_000)
      assert out.() == 3
    end

    test "the medical bay is attacked in waves until its fiend is dead" do
      zone = zone()
      player = enter_sturdy(zone, connection(), position: wl(49_654), id: 7_701)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)
      move(zone, player, wl(16_400))
      for id <- [228, 1005, 1007, 229, 230], do: :ok = activity(zone, {:advance, @event, id, 60})
      await_status(zone, @event, 4698, :active)

      # (the phases' own packs stand there too: the waves count only what they spawned)
      standing = fn -> alive_of(zone, 36_506) + alive_of(zone, 36_505) end
      before = standing.()
      for _ <- 1..4, do: map_hook(zone, :on_timer, [{:wave, "medbay"}, nil])
      assert eventually(fn -> standing.() == before + 9 end, 5_000)
      map_hook(zone, :on_timer, [{:wave, "medbay"}, nil])
      Process.sleep(200)
      assert standing.() == before + 9, "the cap holds"

      kill_all(zone, [53_820])
      await_status(zone, @event, 4698, :succeeded)
      after_fiend = standing.()
      map_hook(zone, :on_timer, [{:wave, "medbay"}, nil])
      Process.sleep(200)
      assert standing.() == after_fiend, "the fiend is dead: no more"
    end
  end
end
