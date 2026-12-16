defmodule BezgelorWorld.Shiphand.FragmentZeroSkeechKillsTest do
  @moduledoc """
  They Came from Fragment Zero!: the optional objective "Eliminate Skeech" (4416, count 20, TargetGroup 12254 = the Space
  Skeech Brawler, Fighter, Berserker and Shaman, Creature2 67516 / 67518 / 67519 / 67520) counts the Skeech the group kills,
  through the normal kill path: the surface hordes and the Skeech of the Biomatics Chamber (reports 1249 and 1750: the kills
  did not count).
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorWorld.Scripts.FragmentZero

  @event 680
  @skeech [67_516, 67_518, 67_519, 67_520]
  @veteran_skeech [69_629, 69_630, 69_631, 69_632]

  defp zone, do: shiphand_zone(FragmentZero, FragmentZero.Event, @event)

  defp veteran_zone,
    do:
      start_zone(
        scripts: [
          {:map, :all, FragmentZero, nil},
          {:public_event, [@event], FragmentZero.Event, nil}
        ],
        instance: %{kind: :expedition, owner: nil, difficulty: 1, defeated: []}
      )

  defp alive_skeech(zone, ids \\ @skeech) do
    for id <- ids,
        c <- creatures_of(zone, id, {0.0, 0.0, 0.0}, 100_000.0),
        c.ai.state != :dead,
        do: c
  end

  # ServerPublicEventObjectiveUpdate starts with the objective id (15 bits).
  defp objective_update?(id, timeout) do
    receive do
      {:sent, :server_public_event_objective_update, data, _verdict} ->
        {:ok, got, _} =
          BezgelorProtocol.PacketReader.read_bits(BezgelorProtocol.PacketReader.new(data), 15)

        got == id or objective_update?(id, timeout)

      {:sent, _op, _data, _verdict} ->
        objective_update?(id, timeout)
    after
      timeout -> false
    end
  end

  defp start(zone \\ zone()) do
    player = enter_sturdy(zone, connection(), position: wl(48_725), id: 7_701)
    flush()
    assert eventually(fn -> event(zone, @event) end, 3_000)
    assert %{status: :active, count: 0} = objective(zone, @event, 4416)
    {zone, player}
  end

  test "each surface Skeech the group kills counts for Eliminate Skeech" do
    {zone, _player} = start()

    for _ <- 1..4, do: trigger(zone, "FragmentZero", :on_timer, [{:wave, "hordes"}, nil])
    assert eventually(fn -> length(alive_skeech(zone)) == 12 end, 5_000)

    flush()

    for n <- 1..12 do
      [c | _] = alive_skeech(zone)
      damage(zone, c.entity.guid, player_guid(), 100_000_000)

      assert eventually(fn -> objective(zone, @event, 4416).count == n end, 5_000),
             "after #{n} kills: #{inspect(objective(zone, @event, 4416))}"
    end

    # and the group's tracker is told: an objective update of 4416 reaches the player
    assert objective_update?(4416, 5_000), "no ServerPublicEventObjectiveUpdate of 4416"
  end

  test "the Skeech of the Biomatics Chamber count too" do
    {zone, player} = start()

    # The run to the Biomatics Chamber, as in fragment_zero_test.
    move(zone, player, wl(48_709))
    await_status(zone, @event, 4422, :active)
    move(zone, player, wl(49_225))
    await_status(zone, @event, 4425, :active)
    assert eventually(fn -> count_of(zone, 67_999) + count_of(zone, 68_000) == 8 end, 10_000)
    kill_all(zone, [67_999, 68_000])
    await_status(zone, @event, 4426, :active)
    assert eventually(fn -> count_of(zone, 67_526) == 1 end, 10_000)
    move(zone, player, wl(48_711))
    await_status(zone, @event, 4426, :succeeded)
    move(zone, player, wl(48_521))
    await_status(zone, @event, 4421, :succeeded)
    kill_all(zone, [67_527, 67_528, 67_526])
    for id <- [4423, 4449, 4450], do: await_status(zone, @event, id, :succeeded)
    advance(zone, @event, 4424)
    await_status(zone, @event, 4424, :succeeded)
    move(zone, player, wl(48_717))
    await_status(zone, @event, 4427, :succeeded)
    await_status(zone, @event, 4429, :active)
    move(zone, player, wl(48_712))
    assert eventually(fn -> length(alive_skeech(zone)) >= 20 end, 10_000)

    before = objective(zone, @event, 4416).count

    for n <- 1..3 do
      [c | _] = alive_skeech(zone)
      damage(zone, c.entity.guid, player_guid(), 100_000_000)

      assert eventually(fn -> objective(zone, @event, 4416).count == before + n end, 5_000),
             "after #{n} kills: #{inspect(objective(zone, @event, 4416))}"
    end
  end

  # On veteran the hordes are the veteran rows (69629-69632, the "Veteran Fragment Zero" twins of 67516-67520), which no
  # TargetGroup lists: the objective counts them as it counts the normal rows.
  test "on veteran, the veteran Skeech count for Eliminate Skeech" do
    {zone, _player} = start(veteran_zone())

    for _ <- 1..2, do: trigger(zone, "FragmentZero", :on_timer, [{:wave, "hordes"}, nil])
    assert eventually(fn -> length(alive_skeech(zone, @veteran_skeech)) == 6 end, 5_000)
    assert alive_skeech(zone) == []

    for n <- 1..6 do
      [c | _] = alive_skeech(zone, @veteran_skeech)
      damage(zone, c.entity.guid, player_guid(), 100_000_000)

      assert eventually(fn -> objective(zone, @event, 4416).count == n end, 5_000),
             "after #{n} kills: #{inspect(objective(zone, @event, 4416))}"
    end
  end
end
