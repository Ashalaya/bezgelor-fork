defmodule BezgelorWorld.Housing.PlugChallengeFlowTest do
  @moduledoc """
  A plug's challenge through the real residence zone instance (GitHub #1020): the Prospector Plot
  on plot 6 stands its Detonator and Mine Spots on the plot; Gold Grab is unlocked when the owner
  walks onto the plot, not before; the Detonator starts it and wakes the Mine Spots. The Moonshiner
  Cabin on plot 1 stands its vat and stations; jumps in the vat start and count This Ain't No
  Bathtub Hooch!, and its stations count in the brew's order. The Whirlwind on plot 2 launches a
  player up its funnel, and its crystals start and count Rider on the Storm. The Weather Control
  Station on plot 3 boosts the players on it; its container starts Grounding the Storm and
  discharges it, the sixth strike in a row fails it, and surviving completes it. The Cubig Feeder
  on plot 4 starts When Cubigs Fly and brings its Bigpig, which bounces a player; its Cubigs count.
  The Ice Pond on plot 1 makes its ice slippery; its scanner starts Ice Anomalies, and an anomaly
  run into counts and moves on. The Eldan Excavation on plot 1 starts Cracking the Code at its
  Research Desk, and its units count in the code's order. The Lopp Party on plot 1 starts Shiny
  Vind Chase at its incense, and a vind run into counts while the incense's spell is on the player.
  The Bone Pit on plot 5 starts That's the Spirit! at its Spirit Zapper; a spirit selected is
  zapped, dragged to a trapper and counts, and the trapper is dark for the next; a player with the
  zapper's aura holds its gun.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorWorld.Housing.{Commands, PlugChallenges}
  alias BezgelorWorld.{Instances}
  alias BezgelorWorld.Instances.Manager

  alias BezgelorWorld.Scripts.Housing.{
    BathtubHooch,
    CrackingTheCode,
    GoldGrab,
    GroundingTheStorm,
    IceAnomalies,
    RiderOnTheStorm,
    ShinyVindChase,
    ThatsTheSpirit,
    WhenCubigsFly
  }

  alias BezgelorWorld.Spell.SupportEffects
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{HousingPlugs, Instance, InstanceSupervisor, OutfitAuras}

  @open 625
  @gold_grab 963
  @hooch 649
  @rider 631
  @storm 743
  @funnel 37_662
  @crystal 37_718
  @container 42_307
  @strike_unit 42_365
  @detonator 45_594
  @mine_spot 45_802
  @nugget 45_591
  @vat 49_012
  @spigot 39_144
  @cubigs 990
  @anomalies 747
  @feeder 45_419
  @spawnpoint 47_863
  @bigpig 45_439
  @flying_cubig 47_901
  @golden_cubig 50_295
  @safe_fall 41_888
  @scanner 42_370
  @anomaly 42_327
  @code 632
  @machine 37_741
  @desk 41_266
  @vind_chase 740
  @incense 42_280
  @vind 42_278
  @spirits 636
  @zapper 37_881
  @spirit 37_810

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

  test "the Whirlwind: its funnel launches a player, and a crystal touched starts and counts Rider on the Storm",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)

    {_reply, _state} = Commands.run(["plug", "2", "212"], state)

    assert wait_until(
             fn -> length(units(key, @funnel)) == 1 and length(units(key, @crystal)) == 24 end,
             5_000
           )

    %{2 => %{area: area, challenges: [@rider]}} = HousingPlugs.challenge_plots(zone_state(key))

    for c <- units(key, @funnel) ++ units(key, @crystal),
        do: assert(PlugChallenges.inside?(area, position(c)))

    # Into the funnel's foot: it casts Dust Devil Swoop on the player, whose launch row (ForcedMove
    # kind 11) is listed for the player's own client to jump; the server does not move the player.
    trace_rows(GenServer.whereis(Instance.via_tuple(elem(key, 0), elem(key, 1))))
    [funnel] = units(key, @funnel)
    {fx, fy, fz} = position(funnel)
    at_foot = {fx + 1.0, fy, fz}
    Instance.player_moved(key, guid, at_foot, nil)

    assert launched(guid) == RiderOnTheStorm.swoop()
    assert zone_state(key).entities[guid].position == at_foot

    # The swoop's rows run 1 ms after its cast (delayTime 1), on a timer of the zone's own.
    assert wait_until(
             fn ->
               BezgelorWorld.Script.Context.has_aura?(
                 %BezgelorWorld.Script.Context{z: zone_state(key)},
                 guid,
                 RiderOnTheStorm.swoop()
               )
             end,
             1_000
           )

    # A crystal flown through between two position updates starts the challenge and counts one; a
    # second counts two; the first, flown through again, counts nothing (it is out of the player's
    # sight). Standing at a crystal's unit, under its model, takes nothing.
    [first, second, third | _] = units(key, @crystal)
    fly_through(key, guid, first, {fx, fy, fz})
    assert wait_until(fn -> match?(%{count: 1}, running(key, guid, @rider)) end, 3_000)

    # Taken, it plays the glow and the sound of Algoroc's Loftite crystals for its taker: the player
    # casts the spell on itself for its visuals alone, and its Go lists the player as the target
    # (0x4, with which the client plays the spell's target visuals) with no effect.
    assert %{flags: flags, effects: []} = self_entry(guid, RiderOnTheStorm.crystal_visual())
    assert Bitwise.band(flags, 0x4) != 0

    fly_through(key, guid, second, {fx, fy, fz})
    assert wait_until(fn -> match?(%{count: 2}, running(key, guid, @rider)) end, 3_000)

    fly_through(key, guid, first, {fx, fy, fz})
    Instance.player_moved(key, guid, position(third), nil)
    Process.sleep(600)
    assert running(key, guid, @rider).count == 2
  end

  # Out from the funnel's axis across a crystal's model, 5 m each side of it (out of its reach at
  # both updates), then down to the plot's ground away from the funnel. The crystals of a ring are
  # 5 m apart: a path out from the axis passes 4.6 m from the next ones. Up to the first point and
  # down from the last one are relocations (over 20 m), which count only where they end.
  defp fly_through(key, guid, crystal, {fx, fy, fz}) do
    {x, y, z} = position(crystal)
    y = y + RiderOnTheStorm.crystal_height()
    out = :math.sqrt((x - fx) ** 2 + (z - fz) ** 2)
    {ux, uz} = {(x - fx) / out, (z - fz) / out}
    Instance.player_moved(key, guid, {x - 5.0 * ux, y, z - 5.0 * uz}, nil)
    Instance.player_moved(key, guid, {x + 5.0 * ux, y, z + 5.0 * uz}, nil)
    Instance.player_moved(key, guid, {fx + 12.0, fy, fz + 12.0}, nil)
  end

  # Player `guid`'s entry in the ServerSpellGo of its cast of `spell4_id` (the packets reach the
  # player's connection, the test process), or nil when no such cast started within a second.
  defp self_entry(guid, spell4_id) do
    receive do
      {:"$gen_cast", {:send_packet, :server_spell_start, bin}} ->
        case SpellPacketDecode.start(bin) do
          %{spell4_id: ^spell4_id, caster_id: ^guid, server_unique_id: id} -> go_entry(id, guid)
          _ -> self_entry(guid, spell4_id)
        end
    after
      1_000 -> nil
    end
  end

  defp go_entry(id, guid) do
    receive do
      {:"$gen_cast", {:send_packet, :server_spell_go, bin}} ->
        case SpellPacketDecode.go(bin) do
          %{server_unique_id: ^id, targets: targets} -> Enum.find(targets, &(&1.unit_id == guid))
          _ -> go_entry(id, guid)
        end
    after
      1_000 -> nil
    end
  end

  # The ForcedMove rows (effect type 3) the zone works out: a trace copies the units
  # (BezgelorWorld.Zone.TrampolinePadsZoneTest).
  defp trace_rows(pid) do
    {:module, _} = Code.ensure_loaded(SupportEffects)
    forced_move = [3 | List.duplicate(:_, 8)]
    :erlang.trace_pattern({SupportEffects, :apply, 9}, [{forced_move, [], [{:return_trace}]}], [])
    :erlang.trace(pid, true, [:call])
    on_exit(fn -> :erlang.trace_pattern({SupportEffects, :apply, 9}, false, []) end)
  end

  # The spell of the next kind 11 row listed for player `guid`, or nil.
  defp launched(guid) do
    receive do
      {:trace, _, :return_from, {SupportEffects, :apply, 9}, {targets, _, _}} ->
        row_spell(targets, guid) || launched(guid)
    after
      5_000 -> nil
    end
  end

  defp row_spell(targets, guid) do
    Enum.find_value(targets, fn %{unit: unit, effects: effects} ->
      unit.guid == guid and
        Enum.find_value(effects, fn
          %{entry: %{effectType: 3, dataBits00: 11, spellId: spell}} -> spell
          _ -> nil
        end)
    end)
  end

  test "the Weather Control Station: the boost on the plot, the container starts the storm, six strikes in a row fail it",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)

    {_reply, _state} = Commands.run(["plug", "3", "349"], state)

    assert wait_until(
             fn ->
               length(units(key, @container)) == 1 and length(units(key, @strike_unit)) == 8
             end,
             5_000
           )

    %{3 => %{area: area, challenges: [@storm]}} = HousingPlugs.challenge_plots(zone_state(key))
    [container] = units(key, @container)
    {cx, cy, cz} = position(container)
    assert PlugChallenges.inside?(area, {cx, cy, cz})

    # On the platform beside the container: the Weatherman Utility Boost.
    Instance.player_moved(key, guid, {cx + 1.5, cy - 1.0, cz}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @storm) end, 3_000)
    assert wait_until(fn -> boosted?(key, guid) end, 3_000)

    # Using the container starts the challenge.
    use_container(key, guid)
    assert wait_until(fn -> running(key, guid, @storm) != nil end, 3_000)

    # Five strikes, a discharge, then five more: still running.
    landed = fn n ->
      for _ <- 1..n, do: trigger(key, "ElectrostaticContainer", :on_timer, [:landed, nil])
    end

    landed.(5)
    use_container(key, guid)
    Process.sleep(200)
    landed.(5)
    Process.sleep(200)
    assert running(key, guid, @storm) != nil

    # The sixth in a row overloads the container: the challenge fails and the player is thrown off
    # the platform onto the plot's ground.
    landed.(1)
    assert wait_until(fn -> running(key, guid, @storm) == nil end, 3_000)

    assert wait_until(
             fn ->
               {_, y, _} = zone_state(key).entities[guid].position
               abs(y - area.y) < 0.5
             end,
             3_000
           )

    # Off the plot: the boost goes.
    Instance.player_moved(key, guid, {area.x_max + 20.0, area.y, area.z_max + 20.0}, nil)
    assert wait_until(fn -> not boosted?(key, guid) end, 3_000)
  end

  test "Grounding the Storm completes when it is survived", %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)

    {_reply, _state} = Commands.run(["plug", "3", "349"], state)
    assert wait_until(fn -> length(units(key, @container)) == 1 end, 5_000)

    [container] = units(key, @container)
    {cx, cy, cz} = position(container)
    Instance.player_moved(key, guid, {cx + 1.5, cy - 1.0, cz}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @storm) end, 3_000)

    me = self()
    handler = "storm-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:bezgelor, :script, :creature_spell],
      fn _event, _m, meta, _ -> send(me, {:creature_spell, meta.creature_id, meta.spell4_id}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    use_container(key, guid)
    assert wait_until(fn -> running(key, guid, @storm) != nil end, 3_000)

    # Lightning strikes the platform: a Lightning Strike unit casts the 3 s strike.
    assert spell_from(@strike_unit, [42_764], 6_000) == 42_764

    trigger(key, "ElectrostaticContainer", :on_timer, [{:survived, guid}, nil])
    assert wait_until(fn -> running(key, guid, @storm) == nil end, 3_000)

    assert match?(
             %{challenges: %{records: %{@storm => %{completion_count: n}}}} when n >= 1,
             challenges(key, guid)
           )
  end

  test "the Cubig Feeder: the feeder starts When Cubigs Fly and brings the Bigpig, whose bounce and the Cubigs' count",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)

    {_reply, _state} = Commands.run(["plug", "4", "141"], state)

    assert wait_until(
             fn ->
               length(units(key, @feeder)) == 1 and length(units(key, @spawnpoint)) == 1 and
                 length(units(key, @flying_cubig)) == 16 and
                 length(units(key, @golden_cubig)) == 1
             end,
             5_000
           )

    %{4 => %{area: area, challenges: [@cubigs]}} = HousingPlugs.challenge_plots(zone_state(key))

    for c <- units(key, @feeder) ++ units(key, @flying_cubig) ++ units(key, @golden_cubig),
        do: assert(PlugChallenges.inside?(area, position(c)))

    # Beside the feeder: unlocked; no Bigpig before the challenge runs. The feeder unit is the
    # invisible man (the plot's map draws the feeder).
    [feeder] = units(key, @feeder)
    assert feeder.entity.display_info == PlugChallenges.invisible_display()

    {fx, fy, fz} = position(feeder)
    away = {fx + 7.0, fy, fz + 7.0}
    Instance.player_moved(key, guid, {fx + 1.5, fy, fz}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @cubigs) end, 3_000)
    assert units(key, @bigpig) == []

    # The feeder's timing window passed: the challenge starts and the Bigpig lies at its spawn point.
    use_feeder(key, guid)
    assert wait_until(fn -> running(key, guid, @cubigs) != nil end, 3_000)
    assert wait_until(fn -> length(units(key, @bigpig)) == 1 end, 3_000)
    [bigpig] = units(key, @bigpig)
    [spawnpoint] = units(key, @spawnpoint)
    assert position(bigpig) == position(spawnpoint)

    # Into the Bigpig's body: it casts Cubig Bounce, whose launch row the player's client jumps, and
    # Safe Fall comes with it.
    trace_rows(GenServer.whereis(Instance.via_tuple(elem(key, 0), elem(key, 1))))
    {bx, by, bz} = position(bigpig)
    Instance.player_moved(key, guid, {bx + 2.0, by, bz}, nil)
    assert launched_by(guid, WhenCubigsFly.bounce())
    assert wait_until(fn -> has_aura?(key, guid, @safe_fall) end, 3_000)
    Instance.player_moved(key, guid, away, nil)

    # A Flying Cubig flown through counts one and bounces the player on; flown through again a
    # moment later it counts nothing (it is out of the player's sight); the Golden Cubig counts three.
    [first | _] = units(key, @flying_cubig)
    fly_through_cubig(key, guid, first, away)
    assert wait_until(fn -> match?(%{count: 1}, running(key, guid, @cubigs)) end, 3_000)
    assert launched_by(guid, WhenCubigsFly.cubig_bounce())
    assert wait_until(fn -> hidden?(key, guid, first) end, 3_000)

    Process.sleep(600)
    fly_through_cubig(key, guid, first, away)
    Process.sleep(600)
    assert running(key, guid, @cubigs).count == 1

    [golden] = units(key, @golden_cubig)
    fly_through_cubig(key, guid, golden, away)
    assert wait_until(fn -> match?(%{count: 4}, running(key, guid, @cubigs)) end, 3_000)

    # No one runs it any more: the Bigpig goes; the Cubigs stay.
    :ok = Instance.activity(key, {:challenge, guid, :abandon, @cubigs, 1})
    assert wait_until(fn -> units(key, @bigpig) == [] end, 3_000)
    assert length(units(key, @flying_cubig)) == 16
  end

  # Up through a Cubig's body (its model drawn `cubig_height` above its unit), from 5 m under it to
  # 5 m over it, then back to the ground at `away`.
  defp fly_through_cubig(key, guid, cubig, away) do
    {x, y, z} = position(cubig)
    y = y + WhenCubigsFly.cubig_height()
    Instance.player_moved(key, guid, {x, y - 5.0, z}, nil)
    Instance.player_moved(key, guid, {x, y + 5.0, z}, nil)
    Instance.player_moved(key, guid, away, nil)
  end

  # Is `unit` out of player `guid`'s sight, by a script (`{:hide_from, ...}`)?
  defp hidden?(key, guid, unit),
    do:
      unit.entity.guid in Map.get(zone_state(key).player_info[guid], :script_hidden, MapSet.new())

  defp use_feeder(key, guid),
    do:
      trigger(key, "CubigFeeder", :on_activate, [
        %{guid: guid},
        %{creature_id: @feeder},
        :activate
      ])

  # Is a kind 11 row of `spell` listed for player `guid` within 5 s (other launches skipped)?
  defp launched_by(guid, spell) do
    case launched(guid) do
      ^spell -> true
      nil -> false
      _other -> launched_by(guid, spell)
    end
  end

  test "the Ice Pond: the scanner starts Ice Anomalies, the ice is slippery, an anomaly run into counts and moves on",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)

    {_reply, _state} = Commands.run(["plug", "1", "366", "2"], state)
    assert wait_until(fn -> length(units(key, @scanner)) == 1 end, 5_000)

    %{1 => %{area: %{discs: [_ | _]} = area, challenges: [@anomalies]}} =
      HousingPlugs.challenge_plots(zone_state(key))

    [scanner] = units(key, @scanner)
    {sx, sy, sz} = position(scanner)
    assert PlugChallenges.inside?(area, {sx, sy, sz})

    # Beside the scanner, on the grass: unlocked, not slippery.
    Instance.player_moved(key, guid, {sx + 1.0, sy, sz}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @anomalies) end, 3_000)
    Process.sleep(600)
    refute has_aura?(key, guid, IceAnomalies.slippery())

    # The scan starts the challenge; an anomaly appears over the ice, for this player alone.
    trigger(key, "AnomalyScanner", :on_activate, [
      %{guid: guid},
      %{creature_id: @scanner},
      :activate
    ])

    assert wait_until(fn -> running(key, guid, @anomalies) != nil end, 3_000)
    assert wait_until(fn -> length(units(key, @anomaly)) == 1 end, 3_000)
    [anomaly] = units(key, @anomaly)
    spots = IceAnomalies.spots(area)
    assert position(anomaly) in spots
    assert Map.get(anomaly.spawn_def, :only_for) == guid

    # On the ice, away from it: Slippery Ice; back on the grass, it goes.
    {ax, _ay, az} = position(anomaly)

    {ix, _, iz} =
      Enum.find(spots, fn {x, _, z} -> (x - ax) ** 2 + (z - az) ** 2 > 36.0 end)

    Instance.player_moved(key, guid, {ix, area.y, iz}, nil)
    assert wait_until(fn -> has_aura?(key, guid, IceAnomalies.slippery()) end, 3_000)
    Instance.player_moved(key, guid, {sx + 1.0, sy, sz}, nil)
    assert wait_until(fn -> not has_aura?(key, guid, IceAnomalies.slippery()) end, 3_000)

    # Run into it on the ice under its light: one counted, its snow burst plays on the player (a
    # visual-only cast that lists the player as its target, flag 0x4, with no effect), and the
    # next appears elsewhere on the ice.
    Instance.player_moved(key, guid, {ax, area.y, az}, nil)
    assert wait_until(fn -> match?(%{count: 1}, running(key, guid, @anomalies)) end, 3_000)
    assert %{flags: flags, effects: []} = self_entry(guid, IceAnomalies.burst())
    assert Bitwise.band(flags, 0x4) != 0

    assert wait_until(
             fn ->
               match?([%{entity: %{guid: g}}] when g != anomaly.entity.guid, units(key, @anomaly))
             end,
             3_000
           )

    [next] = units(key, @anomaly)
    {nx, _, nz} = position(next)
    assert :math.sqrt((nx - ax) ** 2 + (nz - az) ** 2) >= IceAnomalies.hop_m()

    # No one runs it any more: the anomaly goes.
    :ok = Instance.activity(key, {:challenge, guid, :abandon, @anomalies, 1})
    assert wait_until(fn -> units(key, @anomaly) == [] end, 3_000)
  end

  test "the Eldan Excavation: the Research Desk starts Cracking the Code, its units count in the code's order",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)

    {_reply, _state} = Commands.run(["plug", "1", "306", "2"], state)

    assert wait_until(
             fn ->
               Enum.all?([@desk | CrackingTheCode.units()], &(length(units(key, &1)) == 1))
             end,
             5_000
           )

    %{1 => %{area: area, challenges: [@code]}} = HousingPlugs.challenge_plots(zone_state(key))

    for id <- [@desk | CrackingTheCode.units()],
        [unit] = units(key, id),
        do: assert(PlugChallenges.inside?(area, position(unit)))

    [desk] = units(key, @desk)
    {dx, dy, dz} = position(desk)
    Instance.player_moved(key, guid, {dx + 1.0, dy, dz - 1.0}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @code) end, 3_000)

    # The four units start nothing (the client lets them be used only while the challenge runs);
    # the desk starts it, counts nothing, and the code waits for the machine first.
    for unit <- CrackingTheCode.units(), do: use_code(key, guid, unit)
    Process.sleep(300)
    assert running(key, guid, @code) == nil

    use_code(key, guid, @desk)
    assert wait_until(fn -> match?(%{count: 0}, running(key, guid, @code)) end, 3_000)
    assert wait_until(fn -> match?([@machine, _, _, _], code_waiting(key, guid)) end, 2_000)

    # The desk again, while it runs: nothing.
    use_code(key, guid, @desk)
    Process.sleep(300)
    assert running(key, guid, @code).count == 0
    assert [@machine | _] = code_waiting(key, guid)

    use_code(key, guid, @machine)
    assert wait_until(fn -> match?(%{count: 3}, running(key, guid, @code)) end, 3_000)

    # The round waits for the other three, one at a time: the machine and the units after the
    # awaited one count nothing; each awaited one counts its points.
    [next, later, last] = code_waiting(key, guid)
    assert Enum.sort([next, later, last]) == Enum.sort(CrackingTheCode.units() -- [@machine])

    for out_of_turn <- [@machine, later, last], do: use_code(key, guid, out_of_turn)
    Process.sleep(300)
    assert running(key, guid, @code).count == 3

    count =
      Enum.reduce([next, later, last], 3, fn unit, count ->
        use_code(key, guid, unit)
        count = count + CrackingTheCode.points(unit)
        assert wait_until(fn -> running(key, guid, @code).count == count end, 2_000)
        count
      end)

    # Then a new round, the machine first.
    assert [@machine | _] = code_waiting(key, guid)
    use_code(key, guid, @machine)
    assert wait_until(fn -> running(key, guid, @code).count == count + 3 end, 2_000)
  end

  # A unit of the Eldan Excavation used, its client-side interaction passed.
  defp use_code(key, guid, @machine),
    do:
      trigger(key, "DecryptionMachine", :on_activate, [
        %{guid: guid},
        %{creature_id: @machine},
        :activate
      ])

  defp use_code(key, guid, unit),
    do: trigger(key, "CodeObject", :on_activate, [%{guid: guid}, %{creature_id: unit}, :activate])

  # The units the code waits for, in order (the machine's script's state).
  defp code_waiting(key, guid), do: script_state(key, "DecryptionMachine").waiting[guid]

  defp script_state(key, name) do
    %{id: id} = Enum.find(Instance.scripts(key, :list), &(&1.name == name))
    {:ok, state} = Instance.scripts(key, {:state, id})
    state
  end

  test "the Lopp Party: the incense starts Shiny Vind Chase, a vind run into counts while its spell is on the player",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)

    {_reply, _state} = Commands.run(["plug", "1", "344", "2"], state)
    assert wait_until(fn -> length(units(key, @incense)) == 1 end, 5_000)

    %{1 => %{area: area, challenges: [@vind_chase]}} =
      HousingPlugs.challenge_plots(zone_state(key))

    # The incense unit is the invisible man (the plot's map draws the hookah).
    [incense] = units(key, @incense)
    assert incense.entity.display_info == PlugChallenges.invisible_display()
    assert PlugChallenges.inside?(area, position(incense))

    {ix, iy, iz} = position(incense)
    Instance.player_moved(key, guid, {ix, iy, iz + 1.5}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @vind_chase) end, 3_000)
    assert units(key, @vind) == []

    # The incense starts it: a vind at each spot, for this player alone, and its spell on the player.
    use_incense(key, guid)
    assert wait_until(fn -> running(key, guid, @vind_chase) != nil end, 3_000)
    spots = ShinyVindChase.places(area)
    assert wait_until(fn -> length(units(key, @vind)) == length(spots) end, 3_000)

    for vind <- units(key, @vind) do
      assert position(vind) in spots
      assert Map.get(vind.spawn_def, :only_for) == guid
    end

    assert wait_until(fn -> has_aura?(key, guid, ShinyVindChase.incense_spell()) end, 3_000)

    # Run into one: it counts and is gone.
    [first | _] = units(key, @vind)
    Instance.player_moved(key, guid, position(first), nil)
    assert wait_until(fn -> match?(%{count: 1}, running(key, guid, @vind_chase)) end, 3_000)
    assert wait_until(fn -> length(units(key, @vind)) == length(spots) - 1 end, 3_000)
    Instance.player_moved(key, guid, {ix, iy, iz + 1.5}, nil)

    # Without the spell the vinds are out of the player's sight, and one run into counts nothing.
    {:ok, _} = Instance.clear_auras(key, guid)
    [second | _] = units(key, @vind)
    assert wait_until(fn -> hidden?(key, guid, second) end, 3_000)
    Instance.player_moved(key, guid, position(second), nil)
    Process.sleep(600)
    assert running(key, guid, @vind_chase).count == 1

    # The incense again: the spell is back, the vinds too, and that one counts.
    Instance.player_moved(key, guid, {ix, iy, iz + 1.5}, nil)
    use_incense(key, guid)
    assert wait_until(fn -> has_aura?(key, guid, ShinyVindChase.incense_spell()) end, 3_000)
    assert wait_until(fn -> not hidden?(key, guid, second) end, 3_000)
    Instance.player_moved(key, guid, position(second), nil)
    assert wait_until(fn -> match?(%{count: 2}, running(key, guid, @vind_chase)) end, 3_000)

    # No one runs it any more: the vinds go.
    :ok = Instance.activity(key, {:challenge, guid, :abandon, @vind_chase, 1})
    assert wait_until(fn -> units(key, @vind) == [] end, 3_000)
  end

  defp use_incense(key, guid),
    do:
      trigger(key, "CelebratoryIncense", :on_activate, [
        %{guid: guid},
        %{creature_id: @incense},
        :activate
      ])

  test "the Bone Pit: the zapper starts That's the Spirit!, a spirit selected is dragged to a trapper and counts",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)

    {_reply, _state} = Commands.run(["plug", "5", "128"], state)

    assert wait_until(
             fn ->
               length(units(key, @zapper)) == 1 and
                 length(Enum.flat_map(ThatsTheSpirit.trappers(), &units(key, &1))) == 3 and
                 length(units(key, @spirit)) == ThatsTheSpirit.spirit_count()
             end,
             5_000
           )

    %{5 => %{area: area, challenges: [@spirits]}} = HousingPlugs.challenge_plots(zone_state(key))
    trappers = Enum.flat_map(ThatsTheSpirit.trappers(), &units(key, &1))

    for u <- units(key, @zapper) ++ units(key, @spirit) ++ trappers,
        do: assert(PlugChallenges.inside?(area, position(u)))

    [zapper] = units(key, @zapper)
    {zx, zy, zz} = position(zapper)
    Instance.player_moved(key, guid, {zx + 1.0, zy, zz}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @spirits) end, 3_000)

    # A spirit selected before the challenge runs is not zapped.
    [spirit | _] = units(key, @spirit)
    Instance.set_target(key, guid, spirit.entity.guid)
    Process.sleep(500)
    assert script_state(key, "SpiritZapper").drags == %{}

    # The zapper starts it and gives the gun; the spirit selected is zapped and follows.
    use_zapper(key, guid)
    assert wait_until(fn -> running(key, guid, @spirits) != nil end, 3_000)
    assert wait_until(fn -> has_aura?(key, guid, ThatsTheSpirit.equipped()) end, 3_000)

    # (the aura's DisguiseOutfit puts its ItemDisplay, a two-handed rifle, in the main weapon's slot)
    assert {20, 2332, 0} in OutfitAuras.outfit_visuals(zone_state(key).player_info[guid])
    assert zap_started?(guid, spirit.entity.guid)
    assert %{^guid => %{spirit: dragged}} = script_state(key, "SpiritZapper").drags
    assert dragged == spirit.entity.guid

    # To a trapper: the spirit is taken and counts.
    [trapper, other | _] = trappers
    {tx, ty, tz} = position(trapper)
    Instance.player_moved(key, guid, {tx + 1.0, ty, tz}, nil)
    assert wait_until(fn -> match?(%{count: 1}, running(key, guid, @spirits)) end, 5_000)
    # (the trapper goes dark: its model's first state)
    assert stand_state_sent?(trapper.entity.guid, PlugChallenges.trapper_dark(), 3_000)
    # (still selected as it goes, it is not zapped again)
    refute match?(%{^guid => %{spirit: ^dragged}}, script_state(key, "SpiritZapper").drags)

    assert wait_until(
             fn -> Enum.all?(units(key, @spirit), &(&1.entity.guid != dragged)) end,
             3_000
           )

    # The next one to the same trapper, dark now: in its reach it counts nothing; to another, it
    # counts (zapped again, still selected, if its drag ran out).
    Instance.player_moved(key, guid, {zx + 1.0, zy, zz}, nil)
    [next | _] = units(key, @spirit)
    Instance.set_target(key, guid, next.entity.guid)
    next_guid = next.entity.guid

    assert wait_until(
             fn ->
               match?(%{^guid => %{spirit: ^next_guid}}, script_state(key, "SpiritZapper").drags)
             end,
             3_000
           )

    Instance.player_moved(key, guid, {tx + 1.0, ty, tz}, nil)

    assert wait_until(
             fn ->
               BezgelorWorld.Script.Context.distance(spirit_at(key, next), {tx, ty, tz}) <=
                 ThatsTheSpirit.trap_range()
             end,
             5_000
           )

    Process.sleep(3 * ThatsTheSpirit.watch_ms())
    assert running(key, guid, @spirits).count == 1

    {ox, oy, oz} = position(other)
    Instance.player_moved(key, guid, {ox + 1.0, oy, oz}, nil)
    assert wait_until(fn -> match?(%{count: 2}, running(key, guid, @spirits)) end, 10_000)

    # The first trapper is lit again once its dark time is over.
    assert stand_state_sent?(
             trapper.entity.guid,
             PlugChallenges.trapper_lit(),
             ThatsTheSpirit.dark_ms() + 3_000
           )

    # No one runs it any more: the gun goes.
    :ok = Instance.activity(key, {:challenge, guid, :abandon, @spirits, 1})
    assert wait_until(fn -> not has_aura?(key, guid, ThatsTheSpirit.equipped()) end, 3_000)
  end

  # Where a spirit is now, on its way (its last move's start and end are stored).
  defp spirit_at(key, spirit) do
    zs = zone_state(key)
    now = System.monotonic_time(:millisecond)

    case BezgelorWorld.Zone.Creatures.get(zs.zone_creatures, spirit.entity.guid, now) do
      %{entity: %{position: {_, _, _} = p}} -> p
      _ -> {1.0e9, 0.0, 1.0e9}
    end
  end

  defp use_zapper(key, guid),
    do:
      trigger(key, "SpiritZapper", :on_activate, [
        %{guid: guid},
        %{creature_id: @zapper},
        :plain
      ])

  # Was the unit's StandState `stand_state` sent to the player within `timeout` ms
  # (ServerEntityStandState: the unit id, then the state in 4 bits)?
  defp stand_state_sent?(unit, stand_state, timeout) do
    receive do
      {:"$gen_cast",
       {:send_packet, :server_entity_stand_state, <<^unit::little-32, b, _::binary>>}}
      when Bitwise.band(b, 0xF) == stand_state ->
        true
    after
      timeout -> false
    end
  end

  # Did the player start a cast of the Spirit Zapper at `target` within 3 s (ServerSpellStart)?
  defp zap_started?(guid, target) do
    receive do
      {:"$gen_cast", {:send_packet, :server_spell_start, bin}} ->
        case SpellPacketDecode.start(bin) do
          %{spell4_id: 40_716, caster_id: ^guid, primary_target_id: ^target} -> true
          _ -> zap_started?(guid, target)
        end
    after
      3_000 -> false
    end
  end

  defp has_aura?(key, guid, spell),
    do:
      BezgelorWorld.Script.Context.has_aura?(
        %BezgelorWorld.Script.Context{z: zone_state(key)},
        guid,
        spell
      )

  # The container's use is a rapid-tap window of the client's (ClientSideInteraction 58): the
  # zone counts it when the client answers, so the test calls the script as that answer would.
  defp use_container(key, guid),
    do:
      trigger(key, "ElectrostaticContainer", :on_activate, [
        %{guid: guid},
        %{creature_id: @container},
        :activate
      ])

  defp boosted?(key, guid),
    do:
      BezgelorWorld.Script.Context.has_aura?(
        %BezgelorWorld.Script.Context{z: zone_state(key)},
        guid,
        GroundingTheStorm.boost()
      )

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
