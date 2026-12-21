defmodule BezgelorWorld.Housing.PlugChallengeFlowTest do
  @moduledoc """
  A plug's challenge through the real residence zone instance (GitHub #1020): the Prospector Plot
  on plot 6 stands its Detonator and Mine Spots on the plot; Gold Grab is unlocked when the owner
  walks onto the plot, not before; the Detonator starts it and wakes the Mine Spots. The Moonshiner
  Cabin on plot 1 stands its vat and stations; jumps in the vat start and count This Ain't No
  Bathtub Hooch!, and its stations count in the brew's order.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorWorld.Housing.{Commands, PlugChallenges}
  alias BezgelorWorld.{Instances}
  alias BezgelorWorld.Instances.Manager
  alias BezgelorWorld.Scripts.Housing.{BathtubHooch, GoldGrab}
  alias BezgelorWorld.Zone.{HousingPlugs, Instance, InstanceSupervisor}

  @open 625
  @gold_grab 963
  @hooch 649
  @detonator 45_594
  @mine_spot 45_802
  @nugget 45_591
  @vat 49_012
  @spigot 39_144

  # The challenge indexes are built at start-up (`BezgelorWorld.Warmup`); left lazy, the zone's first
  # challenge tick builds them and stalls for a second or two. The quest tag givers are read at the first
  # unit activation.
  setup_all do
    :ok = BezgelorWorld.Challenge.warm()
    _ = BezgelorWorld.Quest.TagAuras.givers()
    :ok
  end

  setup do
    {:ok, account} =
      Accounts.create_account(
        "plugch#{System.unique_integer([:positive])}@test.com",
        "password123"
      )

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{
            name: "PlugRealm",
            address: "127.0.0.1",
            port: 24000,
            type: :pve
          }),
          1
        )

    {:ok, owner} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Owner#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 166,
        level: 20,
        world_id: @open,
        world_zone_id: 0,
        location_x: 10.0,
        location_y: 20.0,
        location_z: 30.0
      })

    old = Application.get_env(:bezgelor_world, :housing_build_ms)
    Application.put_env(:bezgelor_world, :housing_build_ms, 40)

    on_exit(fn ->
      if old == nil,
        do: Application.delete_env(:bezgelor_world, :housing_build_ms),
        else: Application.put_env(:bezgelor_world, :housing_build_ms, old)

      for {world, id} <- [{@open, 1}] ++ Enum.map(Instances.list(), & &1.key) do
        Instances.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end
    end)

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:ok, owner: owner, state: state}
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, _packets, state} = WorldEntryHandler.handle(<<>>, state)
    _ = Manager.call(:list)
    state
  end

  defp at_home(state, owner) do
    {:reply_multi_world_encrypted, _, state} =
      CharacterSelectHandler.handle(<<owner.id::little-64>>, state)

    state = enter_world(state)
    {_packets, state} = Commands.run(["home"], state)
    state = enter_world(state)
    key = state.session_data.zone_key
    {state, key}
  end

  defp zone_state(key),
    do: :sys.get_state(GenServer.whereis(Instance.via_tuple(elem(key, 0), elem(key, 1))))

  defp units(key, creature_id) do
    for %{entity: %{creature_id: ^creature_id}} = c <-
          BezgelorWorld.Zone.Creatures.list(zone_state(key).zone_creatures),
        do: c
  end

  defp player(key), do: zone_state(key).player_info |> Map.keys() |> List.first()
  defp challenges(key, guid), do: Instance.activity(key, {:player_challenges, guid})

  defp unlocked?(key, guid, id),
    do: match?(%{challenges: %{records: %{^id => %{unlocked: true}}}}, challenges(key, guid))

  defp running(key, guid, id),
    do: get_in(challenges(key, guid), [Access.key(:challenges), Access.key(:active), id])

  defp position(%{entity: %{position: {_, _, _} = p}}), do: p
  defp position(%{entity: %{position: [x, y, z]}}), do: {x, y, z}

  test "the Prospector Plot: its units on plot 6, Gold Grab unlocked on the plot, started by the Detonator",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)

    {_reply, _state} = Commands.run(["plug", "6", "283"], state)

    assert wait_until(
             fn ->
               length(units(key, @detonator)) == 1 and length(units(key, @mine_spot)) == 2
             end,
             5_000
           )

    %{6 => %{area: area, challenges: [@gold_grab]}} =
      HousingPlugs.challenge_plots(zone_state(key))

    for c <- units(key, @detonator) ++ units(key, @mine_spot),
        do: assert(PlugChallenges.inside?(area, position(c)))

    # Off the plot (the residence's entrance): not unlocked, however long the player stands there.
    Process.sleep(1_200)
    refute unlocked?(key, guid, @gold_grab)

    [detonator] = units(key, @detonator)
    {x, y, z} = position(detonator)
    Instance.player_moved(key, guid, {x + 0.5, y, z}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @gold_grab) end, 3_000)

    me = self()
    handler = "gold-grab-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:bezgelor, :script, :creature_spell],
      fn _event, _m, meta, _ -> send(me, {:creature_spell, meta.creature_id, meta.spell4_id}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    Instance.activate_unit(key, guid, detonator.entity.guid, :cast)
    assert wait_until(fn -> running(key, guid, @gold_grab) != nil end, 4_000)

    # The Mine Spots wake and channel their explosions.
    assert wait_until(
             fn ->
               zone_state(key)
               |> Map.get(:scripts)
               |> Map.get(:instances)
               |> Enum.count(fn {k, i} ->
                 match?({:creature, _, BezgelorWorld.Scripts.Housing.GoldGrabMineSpot}, k) and
                   i.state.blasting
               end) == 2
             end,
             3_000
           )

    # Their channel sets the charges off (each after its 2 s telegraph) ...
    assert spell_from(@mine_spot, GoldGrab.explosions(), 5_000) in GoldGrab.explosions()

    # ... which leave nuggets (one in ten), and walking onto one counts it.
    assert wait_until(fn -> units(key, @nugget) != [] end, 15_000)
    [nugget | _] = units(key, @nugget)
    assert PlugChallenges.inside?(area, position(nugget))
    Instance.player_moved(key, guid, position(nugget), nil)

    assert wait_until(
             fn -> match?(%{count: n} when n >= 1, running(key, guid, @gold_grab)) end,
             2_000
           )

    assert wait_until(
             fn -> nugget.entity.guid not in Enum.map(units(key, @nugget), & &1.entity.guid) end,
             2_000
           )
  end

  test "the Moonshiner Cabin: jumps in the vat start and count the brew, its stations count in order",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)

    {_reply, _state} = Commands.run(["plug", "1", "261", "2"], state)

    assert wait_until(
             fn -> length(units(key, @vat)) == 1 and length(units(key, @spigot)) == 1 end,
             5_000
           )

    [vat] = units(key, @vat)
    {x, y, z} = position(vat)

    # Two jumps on the grapes: the first starts it, both count.
    Instance.player_moved(key, guid, {x, y, z}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @hooch) end, 3_000)

    for _ <- 1..2 do
      Process.sleep(450)
      Instance.player_moved(key, guid, {x, y + 1.5, z}, nil)
      Process.sleep(450)
      Instance.player_moved(key, guid, {x, y, z}, nil)
    end

    assert wait_until(fn -> match?(%{count: 2}, running(key, guid, @hooch)) end, 3_000)

    # At 20 the spigot counts; the bucket out of turn does not.
    :ok = Instance.activity(key, {:challenge, guid, :advance, @hooch, 18})

    plot =
      HousingPlugs.challenge_plots(zone_state(key))
      |> Enum.find_value(fn {i, p} -> if p.plug == 261, do: i end)

    signal = fn station ->
      trigger(key, "HoochVat", :on_signal, [
        :hooch_used,
        %{player: guid, station: station, plot: plot}
      ])
    end

    signal.(48_559)
    Process.sleep(200)
    assert running(key, guid, @hooch).count == 20

    signal.(@spigot)
    assert wait_until(fn -> running(key, guid, @hooch).count == 21 end, 2_000)
    assert BathtubHooch.turn(21, 48_559, nil) == {:ok, nil}

    # The still out of turn: the Datachron says the bucket's step again, and nothing counts; the
    # bucket then counts.
    signal.(39_158)
    Process.sleep(200)
    assert running(key, guid, @hooch).count == 21

    signal.(48_559)
    assert wait_until(fn -> running(key, guid, @hooch).count == 22 end, 2_000)
  end

  # The first of `spells` a `creature_id` unit executes within `timeout` ms (nil if none).
  defp spell_from(creature_id, spells, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout

    Stream.repeatedly(fn ->
      receive do
        {:creature_spell, ^creature_id, spell} -> spell
      after
        max(deadline - System.monotonic_time(:millisecond), 0) -> :timeout
      end
    end)
    |> Enum.find(&(&1 == :timeout or &1 in spells))
    |> then(&if(&1 == :timeout, do: nil, else: &1))
  end

  defp trigger(key, name, hook, args) do
    %{id: id} = Enum.find(Instance.scripts(key, :list), &(&1.name == name))
    Instance.scripts(key, {:trigger, id, hook, args})
  end
end
