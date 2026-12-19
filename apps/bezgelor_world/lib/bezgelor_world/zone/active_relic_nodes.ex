defmodule BezgelorWorld.Zone.ActiveRelicNodes do
  @moduledoc """
  Active relic nodes: now and then a gathered relic node wakes up as an "Active" node where it
  stood, calls "Initiating security protocol!", and sometimes sends out a Relic Security Probe.
  The Relic Hunter's counterpart of the ore wurm (`BezgelorWorld.Zone.OreWurms`).

  ## What retail had (the evidence)

    * The client's Creature2 table has one "Epic Node" per relic tier, a harvest unit (CreationType
      5) with the tier's own TradeskillHarvestingInfo: "Active Standard Relic Node - Harvesting -
      Relic Hunter - Epic Node - Tier 1" 26456, Accelerated 27266, Advanced 27268, Dynamic 31814,
      Kinetic 31817, and the Frosted Kinetic of Arcterra 73405. Their Creature2Difficulty is 4 (the
      plain nodes' is 2 or 3), and their model is the node's `*_Special.m3`.
    * One "Epic Add" per tier: "Relic Security Probe - Harvesting - Relic Hunter - Tier 1 - Epic Add"
      32083 (level 10), 32085 (15), 32086 (25), 32087 (35), 32088 (45), and the Frosted one 73406.
    * LocalizedText 285587 "Initiating security protocol!".
    * The Jabbithole archive (as Datacube shows it) saw the active node on the plain nodes' spots,
      and the probe on the active node's spots (Ellevar: -2411/-2859, -695/-3503). Looted active
      nodes against looted plain nodes, by Standard Omni-Plasm drops: Ellevar 2,467 / 33,673,
      Celestion 2,974 / 38,741, Algoroc 3,527 / 44,407, Deradune 2,361 / 32,461, about 7 % in each
      zone. Looted probes against looted active nodes (Ellevar): 379 / 2,467, about 15 %.
    * A retail player's account (wildstaronline-archive wiki, "Active standard relic node"): the
      node becomes active once the gathering is done, warns "initiating security protocol", only
      sometimes a single weak drone comes; mine it as long as you can and hit both; up to 10
      Standard Omni-Plasm in all.

  ## What is designed (docs/design/designed-values.md, "Active relic nodes")

    * The chance that a gathered relic node of the open world wakes up as an active node: 7 %
      (`@chance`, the archive's share; tests fix the draw with `put_roll/1`). The plain node gives its
      yield first, as the account says.
    * The chance that an active node sends out a probe: 15 % (`@probe_chance`, the archive's share;
      `put_probe_roll/1`). One probe, which goes for the gatherer.
    * The active node stays `@active_life_ms` if nobody gathers it, and does not come back; the plain
      node comes back as a gathered node does. Gathered, it gives its tier's yield with more of the
      Omni-Plasm (3 to 5) and its Eldan part twice as often (`@active_yield`): the archive saw the
      part in 28 % of active nodes against 13 % of plain ones.
    * The probe gives 1 to 2 of its tier's Omni-Plasm when killed (the archive saw it drop its
      tier's Omni-Plasm), and goes `@probe_life_ms` after it came if it is out of combat.
    * A killed probe opens the teleporter to its tier's Omni-Plasm Laboratory on the active node's
      spot (`BezgelorWorld.Zone.RelicLabs`).

  The zone calls `activate?/3`, `wake/5` and `active?/1` from `Harvest`, `killed/3` from its kill
  credit, and `info/2` for its `{:active_relic, msg}` timers.
  """

  alias BezgelorCore.Entity
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Packets.World.ServerStoryTextUnit
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Harvest.Yields
  alias BezgelorWorld.Zone.{Creatures, Loot, RelicLabs}

  require Logger

  @relic_hunter 18
  # The plain relic nodes of the open world, by TradeskillHarvestingInfo (Standard 17, Accelerated 26,
  # Advanced 27, Dynamic 82, Kinetic 83, Frosted Kinetic 203): the nodes of the laboratories (89-93,
  # 194-198) and the active nodes themselves (84-88, 204) don't wake up.
  @open_world_infos [17, 26, 27, 82, 83, 203]
  # Creature2 "Active <Tier> Relic Node - ... - Epic Node" and "Relic Security Probe - ... - Epic Add", by tier.
  @active %{1 => 26_456, 2 => 27_266, 3 => 27_268, 4 => 31_814, 5 => 31_817}
  @probes %{1 => 32_083, 2 => 32_085, 3 => 32_086, 4 => 32_087, 5 => 32_088}
  # Arcterra's Frosted Kinetic node (info 203) has its own active node and probe.
  @frosted_info 203
  @frosted_active 73_405
  @frosted_probe 73_406
  # LocalizedText "Initiating security protocol!".
  @warning_text 285_587
  @say_range 155.0
  # Designed.
  # The chances, in percent, that a gathered relic node wakes up and that an active node sends out a
  # probe (designed, about the Jabbithole archive's 7 % and 15 %).
  @chance 7
  @probe_chance 15
  @active_life_ms 60_000
  @probe_life_ms 180_000
  @probe_recheck_ms 15_000
  # The line waits for the clients to have the new unit.
  @warning_delay_ms 700
  # The probe comes out a few metres from the node.
  @probe_offset 3.0
  @active_yield [primary_range: {3, 5}, secondary_chance: 0.5]
  @probe_yield {1, 2}

  @doc "The active node and the probe of a plain relic node's harvest info (`BezgelorData.Tradeskills.harvest_node/1`), or nil."
  @spec creatures(map() | nil) :: {pos_integer(), pos_integer()} | nil
  def creatures(%{tradeskill_id: @relic_hunter, harvesting_info_id: @frosted_info}),
    do: {@frosted_active, @frosted_probe}

  def creatures(%{tradeskill_id: @relic_hunter, harvesting_info_id: info_id, tier: tier})
      when info_id in @open_world_infos do
    case {Map.get(@active, tier), Map.get(@probes, tier)} do
      {a, p} when is_integer(a) and is_integer(p) -> {a, p}
      _ -> nil
    end
  end

  def creatures(_info), do: nil

  @doc "Every active node's creature id."
  def active_creatures, do: [@frosted_active | Map.values(@active)]

  @doc "Every probe's creature id."
  def probe_creatures, do: [@frosted_probe | Map.values(@probes)]

  @doc "How long an active node and a probe stay, in ms (designed)."
  def lifetimes, do: %{active: @active_life_ms, probe: @probe_life_ms}

  @doc "The chance in percent (0 to 100) that a gathered relic node wakes up: 7, designed."
  @spec chance() :: number()
  def chance, do: @chance

  @doc "The chance in percent (0 to 100) that an active node sends out a probe: 15, designed."
  @spec probe_chance() :: number()
  def probe_chance, do: @probe_chance

  @doc """
  The random draw (0 to 100) a gathered relic node's wake roll is made with. A test fixes it with
  `put_roll/1`: 0.0 wakes every relic node, 100.0 none (test/test_helper.exs, so that no other
  gathering test meets an active node by chance). Not a server setting.
  """
  @spec roll() :: float()
  def roll, do: draw(:roll)

  @doc "The random draw (0 to 100) an active node's probe roll is made with (`put_probe_roll/1`)."
  @spec probe_roll() :: float()
  def probe_roll, do: draw(:probe_roll)

  @doc false
  # Test seams (`roll/0`, `probe_roll/0`): a fixed draw, or nil for a random one again.
  def put_roll(roll), do: put_draw(:roll, roll)
  @doc false
  def put_probe_roll(roll), do: put_draw(:probe_roll, roll)

  defp draw(key) do
    case :persistent_term.get({__MODULE__, key}, nil) do
      nil -> :rand.uniform() * 100
      fixed -> fixed
    end
  end

  defp put_draw(key, nil), do: :persistent_term.erase({__MODULE__, key})
  defp put_draw(key, roll) when is_number(roll), do: :persistent_term.put({__MODULE__, key}, roll * 1.0)

  # The active nodes' TradeskillHarvestingInfo (84-88, Frosted 204): those woken here and those
  # standing in the Omni-Plasm Laboratories (`RelicLabs`).
  @active_infos [84, 85, 86, 87, 88, 204]

  @doc """
  Does a gathered node give an active node's yield (`yield/1`)? One this module woke up, or one
  of the laboratories' active nodes (the same harvest info).
  """
  @spec active_yield?(map() | nil, map() | nil) :: boolean()
  def active_yield?(spawn_def, info),
    do: active?(spawn_def) or (is_map(info) and info[:harvesting_info_id] in @active_infos)

  @doc "Is the spawn an active node this module woke up?"
  @spec active?(map() | nil) :: boolean()
  def active?(spawn_def), do: is_map(spawn_def) and Map.has_key?(spawn_def, :active_relic)

  @doc """
  Does this gathered node wake up (`Harvest`)? Only a plain relic node of the open world (not a
  residence's, not one of a micro instance), with the chance `chance/0`. `roll` is the random draw
  (0 to 100, `roll/0`).
  """
  @spec activate?(map() | nil, map() | nil, number()) :: boolean()
  def activate?(spawn_def, info, roll \\ roll()) do
    creatures(info) != nil and not active?(spawn_def) and
      not Map.has_key?(spawn_def || %{}, :housing) and
      roll < @chance
  end

  @doc """
  The yield of an active node (`Harvest`): its tier's, with more Omni-Plasm and the Eldan part
  more often (designed, `@active_yield`).
  """
  @spec yield(map() | nil) :: [map()]
  def yield(info), do: Yields.roll(info, &:rand.uniform/0, @active_yield)

  @doc """
  The active node of the gathered `node`'s tier wakes up where it stood, for everyone, and calls
  its warning; with `probe_chance/0` a probe comes out and goes for `guid`. `probe_roll` is the
  draw (0 to 100, `probe_roll/0`).
  """
  @spec wake(map(), non_neg_integer(), Entity.t(), map(), map(), number()) :: map()
  def wake(state, guid, %Entity{} = node, spawn_def, info, probe_roll \\ probe_roll()) do
    {active_id, probe_id} = creatures(info)
    position = (spawn_def[:position] || node.position) |> to_list()

    active_def = %{
      creature_id: active_id,
      position: position,
      rotation: spawn_def[:rotation] || [0.0, 0.0, 0.0],
      area_id: Map.get(spawn_def, :area_id, 0),
      entity_type: 5,
      respawn_time_ms: 0,
      active_relic: %{gatherer: guid, tier: info.tier}
    }

    case Creatures.spawn_dynamic(state.zone_creatures, active_def) do
      {{:ok, active_guid}, zone_creatures} ->
        # Its own "F" prompt, as a plain node's (`Creatures.spawn_harvest_companion/2`).
        zone_creatures = Creatures.spawn_harvest_companion(zone_creatures, active_def)
        state = %{state | zone_creatures: zone_creatures}

        Process.send_after(
          self(),
          {:active_relic, {:expire, active_guid, active_id}},
          @active_life_ms
        )

        Process.send_after(self(), {:active_relic, {:warn, active_guid}}, @warning_delay_ms)

        Logger.info(
          "[ActiveRelicNodes] #{node.creature_id} gathered by #{guid} woke up as #{active_id} (#{active_guid})",
          zone_id: state.zone_id
        )

        # The laboratory its probe opens (`RelicLabs`): the node's tier's; none for the Frosted one.
        lab_tier = if info[:harvesting_info_id] == @frosted_info, do: nil, else: info.tier

        if probe_roll < @probe_chance,
          do: send_probe(state, guid, active_guid, probe_id, position, lab_tier),
          else: state

      {{:error, reason}, _} ->
        Logger.warning(
          "[ActiveRelicNodes] Active node #{active_id} not spawned: #{inspect(reason)}",
          zone_id: state.zone_id
        )

        state
    end
  end

  defp send_probe(state, guid, active_guid, probe_id, [x, y, z], lab_tier) do
    angle = :rand.uniform() * 2 * :math.pi()

    probe_def = %{
      creature_id: probe_id,
      position: [x + @probe_offset * :math.cos(angle), y, z + @probe_offset * :math.sin(angle)],
      rotation: [0.0, 0.0, 0.0],
      entity_type: 0,
      respawn_time_ms: 0,
      # An add: no monster loot of its own (`Zone.Loot`); `killed/3` gives its Omni-Plasm.
      add_of: active_guid,
      # Killed, it opens a laboratory teleporter on the active node's spot (`RelicLabs.probe_killed/4`).
      relic_probe: %{gatherer: guid, at: [x, y, z], tier: lab_tier}
    }

    probe_def =
      case BezgelorWorld.CreatureProperties.faction(probe_id) do
        f when is_integer(f) and f > 0 -> Map.merge(probe_def, %{faction1: f, faction2: f})
        _ -> probe_def
      end

    case Creatures.spawn_dynamic(state.zone_creatures, probe_def) do
      {{:ok, probe_guid}, zone_creatures} ->
        zone_creatures = Creatures.enter_combat(zone_creatures, probe_guid, guid, now())

        Process.send_after(
          self(),
          {:active_relic, {:expire, probe_guid, probe_id}},
          @probe_life_ms
        )

        Logger.info("[ActiveRelicNodes] Probe #{probe_id} (#{probe_guid}) goes for #{guid}",
          zone_id: state.zone_id
        )

        %{state | zone_creatures: zone_creatures}

      {{:error, reason}, _} ->
        Logger.warning("[ActiveRelicNodes] Probe #{probe_id} not spawned: #{inspect(reason)}",
          zone_id: state.zone_id
        )

        state
    end
  end

  @doc """
  A creature died (the zone's kill credit): a probe gives its tier's Omni-Plasm to its killer and
  opens the teleporter to its tier's Omni-Plasm Laboratory (`RelicLabs.probe_killed/4`). Anything
  else: nothing.
  """
  @spec killed(map(), non_neg_integer(), Entity.t()) :: map()
  def killed(state, killer, %Entity{guid: guid, creature_id: creature_id} = probe) do
    with true <- creature_id in probe_creatures(),
         %{spawn_def: %{relic_probe: _} = spawn_def} <- Map.get(state.zone_creatures.creatures, guid),
         {primary, _, _, _} <- Yields.table(probe_info(creature_id)) do
      {low, high} = @probe_yield

      drops = [
        %{
          kind: :item,
          item_id: primary,
          count: Enum.random(low..high),
          quality: 2,
          source: :harvest
        }
      ]

      state
      |> Loot.harvested(killer, probe, drops)
      |> RelicLabs.probe_killed(killer, probe, spawn_def)
    else
      _ -> state
    end
  end

  defp probe_info(creature_id) do
    tier =
      if creature_id == @frosted_probe,
        do: 5,
        else: Enum.find_value(@probes, fn {tier, id} -> if id == creature_id, do: tier end)

    %{tradeskill_id: @relic_hunter, tier: tier}
  end

  @doc "The zone's `{:active_relic, msg}` timers: the warning, and an active node's or a probe's time being up."
  @spec info(map(), term()) :: map()
  def info(state, {:warn, guid}) do
    case Map.get(state.zone_creatures.creatures, guid) do
      %{entity: %Entity{position: position}} -> warn(state, guid, position)
      _ -> state
    end
  end

  def info(state, {:expire, guid, creature_id}) do
    case Map.get(state.zone_creatures.creatures, guid) do
      # A probe still fighting stays until the fight is over.
      %{entity: %Entity{creature_id: ^creature_id}, ai: %{state: :combat}} ->
        Process.send_after(
          self(),
          {:active_relic, {:expire, guid, creature_id}},
          @probe_recheck_ms
        )

        state

      %{entity: %Entity{creature_id: ^creature_id} = e} ->
        zone_creatures = Creatures.remove(state.zone_creatures, guid)

        zone_creatures =
          case companion_of(zone_creatures, e) do
            nil -> zone_creatures
            companion -> Creatures.remove(zone_creatures, companion)
          end

        %{state | zone_creatures: zone_creatures}

      _ ->
        state
    end
  end

  def info(state, _msg), do: state

  # The active node calls its warning to the players near it (ServerStoryTextUnit: the client shows
  # its own line).
  defp warn(state, guid, {x, y, z}) do
    {:ok, writer} =
      ServerStoryTextUnit.write(
        %ServerStoryTextUnit{
          text_id: @warning_text,
          unit_id: guid,
          text_bubble_range: @say_range
        },
        PacketWriter.new()
      )

    data = PacketWriter.to_binary(writer)

    for {pg, %{connection: conn}} <- state.player_info,
        %Entity{position: {px, py, pz}} <- [state.entities[pg]],
        :math.sqrt((px - x) ** 2 + (py - y) ** 2 + (pz - z) ** 2) <= @say_range,
        do: Connection.send_packet(conn, :server_story_text_unit, data)

    state
  end

  defp warn(state, _guid, _position), do: state

  # The invisible "F" companion standing on an active node (`Creatures.spawn_harvest_companion/2`).
  defp companion_of(zone_creatures, %Entity{creature_id: creature_id, position: {x, y, z}}) do
    Enum.find_value(zone_creatures.creatures, fn
      {guid,
       %{spawn_def: %{harvest_companion: ^creature_id}, entity: %Entity{position: {cx, cy, cz}}}} ->
        if abs(cx - x) < 0.5 and abs(cy - y) < 0.5 and abs(cz - z) < 0.5, do: guid

      _ ->
        nil
    end)
  end

  defp companion_of(_zone_creatures, _entity), do: nil

  defp to_list({x, y, z}), do: [x, y, z]
  defp to_list([_, _, _] = list), do: list

  defp now, do: System.monotonic_time(:millisecond)
end
