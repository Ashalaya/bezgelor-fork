defmodule BezgelorWorld.Zone.OreWurms do
  @moduledoc """
  Ore wurms and Wurm Tunnels: now and then a gathered mining node sends up a wurm, and the wurm,
  killed, leaves a tunnel into a solo instance full of nodes, with a timer.

  ## What retail had (the evidence)

    * The wurms are "Epic Node" harvest units of the client's Creature2 table, one per ore tier:
      Iron Wurm 22763, Titanium 34004, Platinum 34006, Xenocite 34007, Galactium 34008 (each with
      TradeskillHarvestingInfo 115-119). A wurm is gathered by breaking it, as any node is
      (`BezgelorWorld.Zone.Harvest`), and drops its tier's ore.
    * The Wurm Tunnel 35379 ("Harvesting - Mining Discovery") has the activate spell 39229
      "Spelunker" ("Harvest as much as you can before the timer runs out.", 121 s).
    * Each zone has its own tunnel world, World.tbl `Map\\MiningMicro<Zone>` (type 10, a micro
      instance), with three starts (WorldLocation2), and its own WorldZone "Wurm Tunnel" under the
      zone (Algoroc 13 -> 2120 in world 3158).
    * Patch notes 2014-07-31 (Mining): "Entering a Wurm Tunnel will now take players to a solo
      instance. Escape Ropes have now been placed at each of the starting locations within a Wurm
      Tunnel. Escape Ropes are exits that will return the player to the location they entered the
      tunnel from. Player will no longer be suddenly kicked out of a Wurm Tunnel once the timer
      runs out. Instead, all the unharvested nodes within the tunnel will despawn."
    * Jabbithole saw wurms and tunnels on the spots of mining nodes, so a wurm takes a node's place.
    * A retail player's account: mining a node gives its chunks or, instead, a wurm comes up that
      drops chunks when fought; defeating the wurm opens the tunnel.

  ## What is designed (docs/design/designed-values.md, "Ore wurms and Wurm Tunnels")

    * The chance that a gathered mining node sends up a wurm instead of giving its ore: 1 % (`@chance`; tests fix the draw with `put_roll/1`).
      Jabbithole's drop counts put it near 1 %.
    * The wurm gives its ore (its tier's yield, `BezgelorWorld.Harvest.Yields`) when it dies, not
      during the fight.
    * The wurm stands where the node was and goes after `@wurm_life_ms` if nobody kills it; the
      node itself comes back as a gathered node does.
    * The tunnel opens where the wurm first came up, for the player who dug it up alone
      (`only_for`; the killer when that player has left the zone), and closes after
      `@tunnel_life_ms` or once used. Using it takes the player to a fresh solo instance of the
      zone's tunnel world (`BezgelorWorld.Instances.Rules.solo?/1`), at one of its starts picked at
      random; the open-world spot becomes the return location the escape rope leads back to.
    * Zones without tunnel data (`wurm_tunnels.json`) get wurms but no tunnel.

  The tunnel world's timer and nodes are `BezgelorWorld.Scripts.WurmTunnel`. The zone calls
  `wurm_instead?/4`, `spawn_wurm/5` and `wurm_killed/4` from `Harvest`, `tunnel_used/3` from its activation hooks and `info/2` for its
  `{:ore_wurm, msg}` timers.
  """

  alias BezgelorCore.Entity
  alias BezgelorData.Store
  alias BezgelorWorld.Zone.Creatures

  require Logger

  @mining 13
  # The wurm of each mining tier (Creature2 "<Ore> Wurm - Harvesting - Mining - Epic Node").
  @wurms %{1 => 22_763, 2 => 34_004, 3 => 34_006, 4 => 34_007, 5 => 34_008}
  # Creature2 35379 "Wurm Tunnel - Harvesting - Mining Discovery".
  @tunnel 35_379
  # Designed lifetimes.
  @wurm_life_ms 300_000
  @tunnel_life_ms 120_000
  # A helper that casts one of the wurm's ProxyLinearAE points (`spew_helper/3`): invisible (the
  # invisible man, Creature2DisplayInfo 21780), gone after its cast (Spew's points last 3 s).
  @invisible_display 21_780
  @helper_life_ms 6_000
  # Spell4 40572 "Undermine" (Burrowed Blitz): the bigger wurms' opener.
  @undermine 40_572
  # Default_Cast_Burrow_Up (ModelSequence 821) in Harvesting_Worm_Metal.m3, about 1.2 s like the nodes' (designed).
  @burst_up_ms 1_200
  @spew_near 3.0
  @spew_far 12.0
  # Creature2 17931 "Q4741_InvisCreature_SpellCaster": an invisible spell caster whose uiFlags (0x2F, as
  # every invisible caster's) give it no nameplate; cast as the wurm's own creature, each helper showed
  # the wurm's name and level (a community tester, 2026-12-15). It takes the wurm's faction and level.
  @helper_creature 17_931
  # The chance that a gathered mining node sends up a wurm (designed, about Jabbithole's 1 %).
  @chance 0.01
  # Health and level of each tier's wurm, as Jabbithole's archive gives them for every one it saw
  # (Iron Wurm 2,888 at level 10, Titanium 5,930 at 15, Platinum 12,953 at 25, Xenocite 19,561 at
  # 35, Galactium 29,941 at 45).
  @wurm_stats %{1 => {2_888, 10}, 2 => {5_930, 15}, 3 => {12_953, 25}, 4 => {19_561, 35}, 5 => {29_941, 45}}
  # A wurm drops a chunk each time it loses a quarter of its health while it is fought (designed:
  # retail dropped chunks during the fight, how many is not known).
  @wurm_steps 4
  @file_name "wurm_tunnels.json"

  @doc "The wurm creature of a mining tier, or nil."
  @spec wurm(pos_integer() | nil) :: pos_integer() | nil
  def wurm(tier), do: Map.get(@wurms, tier)

  @doc "The Wurm Tunnel's creature id."
  def tunnel_creature, do: @tunnel

  @doc "Every wurm creature id."
  def wurm_creatures, do: Map.values(@wurms)

  @doc """
  The ability a wurm opens its fight with (a community tester's account of retail): the Iron Wurm
  Epicenter (70417), the others Undermine (40572). nil for any other creature.
  """
  @spec opener(non_neg_integer()) :: non_neg_integer() | nil
  def opener(22_763), do: 70_417
  def opener(creature_id) when creature_id in [34_004, 34_006, 34_007, 34_008], do: @undermine
  def opener(_creature_id), do: nil

  @doc "How long a wurm and a tunnel stay, in ms (designed)."
  def lifetimes, do: %{wurm: @wurm_life_ms, tunnel: @tunnel_life_ms}

  @doc "The chance (0.0 to 1.0) that a gathered mining node sends up a wurm: 1 %, designed."
  @spec chance() :: float()
  def chance, do: @chance

  @doc """
  The random draw a gathered node's wurm roll is made with (0.0 to 1.0). A test fixes it with
  `put_roll/1`: under 0.01 every mining node sends up a wurm, 1.0 none (test/test_helper.exs, so
  that no other gathering test meets one by chance). Not a server setting.
  """
  @spec roll() :: float()
  def roll do
    case :persistent_term.get({__MODULE__, :roll}, nil) do
      nil -> :rand.uniform()
      fixed -> fixed
    end
  end

  @doc false
  # Test seam (`roll/0`): a fixed draw, or nil for a random one again.
  def put_roll(nil), do: :persistent_term.erase({__MODULE__, :roll})
  def put_roll(roll) when is_number(roll), do: :persistent_term.put({__MODULE__, :roll}, roll * 1.0)

  # -- data ----------------------------------------------------------------------------------

  @doc """
  The tunnels of `wurm_tunnels.json`: `[%{zone_id, world_id, world_zone_id, starts}]`
  (`zone_id` the open-world WorldZone the tunnel leads from).
  """
  @spec tunnels() :: [map()]
  def tunnels do
    case :persistent_term.get({__MODULE__, :tunnels}, nil) do
      nil ->
        tunnels = load()
        :persistent_term.put({__MODULE__, :tunnels}, tunnels)
        tunnels

      tunnels ->
        tunnels
    end
  end

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    with {:ok, body} <- File.read(path),
         {:ok, %{"tunnels" => tunnels} = doc} <- Jason.decode(body) do
      spawns = doc["spawns"] || []

      for t <- tunnels do
        %{
          zone_id: t["zone_id"],
          world_id: t["world_id"],
          world_zone_id: t["world_zone_id"],
          starts: t["starts"] || [],
          node_ids:
            for(s <- spawns, s["world_id"] == t["world_id"], s["entity_type"] == 5, uniq: true, do: s["creature_id"])
        }
      end
    else
      error ->
        Logger.warning("[OreWurms] No tunnel data (#{path}): #{inspect(error)}")
        []
    end
  end

  @doc """
  The creature ids of the mining nodes `wurm_tunnels.json` places in the tunnel world `world_id`
  (entity type 5 there; the spawn loader keeps them as NonPlayer until the zone marks them).
  """
  @spec node_ids(non_neg_integer() | nil) :: [non_neg_integer()]
  def node_ids(world_id) do
    case Enum.find(tunnels(), &(&1.world_id == world_id)) do
      nil -> []
      tunnel -> tunnel.node_ids
    end
  end

  @doc "Is `world_id` a Wurm Tunnel's world?"
  @spec tunnel_world?(non_neg_integer() | nil) :: boolean()
  def tunnel_world?(world_id), do: Enum.any?(tunnels(), &(&1.world_id == world_id))

  @doc "The tunnel of the open-world zone `world_zone_id` or of a zone it lies in, or nil."
  @spec tunnel_for_zone(non_neg_integer() | nil) :: map() | nil
  def tunnel_for_zone(world_zone_id) do
    zones = zone_and_parents(world_zone_id, 0)
    Enum.find(tunnels(), &(&1.zone_id in zones))
  end

  defp zone_and_parents(id, depth) when not is_integer(id) or id <= 0 or depth >= 16, do: []

  defp zone_and_parents(id, depth) do
    case Store.get(:zones, id) do
      {:ok, %{parent_zone_id: parent}} when is_integer(parent) and parent > 0 ->
        [id | zone_and_parents(parent, depth + 1)]

      _ ->
        [id]
    end
  end

  # -- the open world --------------------------------------------------------------------------

  @doc """
  Does this gathered node send up a wurm instead of giving its ore (`Harvest`)? Only a mining
  node of the open world, never a wurm itself, never a node of a tunnel or of a residence, with
  the chance `chance/0`. `roll` is the random draw (0.0 to 1.0, `roll/0`).
  """
  @spec wurm_instead?(map(), map(), map() | nil, float()) :: boolean()
  def wurm_instead?(state, spawn_def, info, roll \\ roll())

  def wurm_instead?(state, spawn_def, %{tradeskill_id: @mining, tier: tier}, roll) do
    wurm(tier) != nil and not wurm?(spawn_def) and not tunnel_world?(state.zone_id) and
      not Map.has_key?(spawn_def || %{}, :housing) and roll < @chance
  end

  def wurm_instead?(_state, _spawn_def, _info, _roll), do: false

  @doc "Is the spawn a wurm this module sent up?"
  @spec wurm?(map()) :: boolean()
  def wurm?(spawn_def), do: is_map(spawn_def) and Map.has_key?(spawn_def, :ore_wurm)

  @doc """
  The wurm of the node's tier comes up where `node` was (`Harvest`, after `wurm_instead?/4`),
  carrying the tunnel world of the zone the gatherer is in (nil where there is none yet).
  """
  @spec spawn_wurm(map(), non_neg_integer(), Entity.t(), map(), map()) :: map()
  def spawn_wurm(state, guid, %Entity{} = node, spawn_def, %{tier: tier}) do
    wurm_id = wurm(tier)
    tunnel = tunnel_for_zone(player_zone(state, guid))

    position = spawn_def[:position] || Tuple.to_list(node.position)

    wurm_def = %{
      creature_id: wurm_id,
      position: position,
      # It comes up facing the one who dug it up: its first Slam went the node's way, at whoever
      # stood behind it (a community tester, 2026-12-15).
      rotation: facing(position, state.entities[guid]) || spawn_def[:rotation] || [0.0, 0.0, 0.0],
      entity_type: 5,
      respawn_time_ms: 0,
      stat_overrides: wurm_stats(tier),
      ore_wurm: %{tunnel_world: tunnel && tunnel.world_id, dug_up_by: guid}
    }

    case Creatures.spawn_dynamic(state.zone_creatures, wurm_def) do
      {{:ok, wurm_guid}, zone_creatures} ->
        # One that opens with Undermine stays under the ground, unseen, until it bursts up at the
        # player with it (`surfaced/2`; a community tester, 2026-12-15).
        zone_creatures =
          if opener(wurm_id) == @undermine,
            do: Creatures.update(zone_creatures, wurm_guid, &burrow/1),
            else: zone_creatures

        Process.send_after(self(), {:ore_wurm, {:expire, wurm_guid, wurm_id}}, @wurm_life_ms)
        send(self(), {:introduce_creature, wurm_guid})
        # It comes up fighting the one who dug it up.
        zone_creatures = Creatures.enter_combat(zone_creatures, wurm_guid, guid, System.monotonic_time(:millisecond))

        Logger.info(
          "[OreWurms] Wurm #{wurm_id} (#{wurm_guid}) came up from node #{node.creature_id} " <>
            "gathered by #{guid}; tunnel world #{inspect(tunnel && tunnel.world_id)}",
          zone_id: state.zone_id
        )

        %{state | zone_creatures: zone_creatures}

      {{:error, reason}, _} ->
        Logger.warning("[OreWurms] Wurm #{wurm_id} not spawned: #{inspect(reason)}", zone_id: state.zone_id)
        state
    end
  end

  defp wurm_stats(tier) do
    case Map.get(@wurm_stats, tier) do
      {health, level} -> [%{stat_id: 0, value: health * 1.0}, %{stat_id: 10, value: level * 1.0}]
      nil -> []
    end
  end

  @doc """
  The health step of a wurm (`Harvest.damaged/4`): it drops a chunk each time it loses one, so
  four over the fight. nil for any other creature.
  """
  @spec health_step(non_neg_integer() | nil) :: pos_integer() | nil
  def health_step(creature_id) do
    with tier when is_integer(tier) <- Enum.find_value(@wurms, fn {t, id} -> if id == creature_id, do: t end),
         {health, _level} <- Map.get(@wurm_stats, tier) do
      div(health, @wurm_steps)
    else
      _ -> nil
    end
  end

  @doc """
  A wurm was killed and gathered by `killer` (`Harvest`): its tunnel opens where the wurm first came
  up, for the player who dug it up alone (the killer when that player has left the zone), when the zone has a tunnel world. That is where its first Undermine burst it
  up (`surfaced/2`), or for the Iron Wurm, which opens with Epicenter, where it spawned (a community
  tester, 2026-12-15).
  """
  @spec wurm_killed(map(), non_neg_integer(), Entity.t(), map()) :: map()
  def wurm_killed(state, killer, %Entity{} = wurm, %{ore_wurm: %{tunnel_world: world_id}} = spawn_def)
      when is_integer(world_id) do
    guid = finder(state, killer, spawn_def)

    tunnel_def = %{
      creature_id: @tunnel,
      position: tunnel_spot(spawn_def) || Tuple.to_list(wurm.position),
      rotation: spawn_def[:rotation] || [0.0, 0.0, 0.0],
      entity_type: 0,
      faction1: 219,
      faction2: 219,
      respawn_time_ms: 0,
      only_for: guid,
      wurm_tunnel: %{world_id: world_id, owner: guid}
    }

    case Creatures.spawn_dynamic(state.zone_creatures, tunnel_def) do
      {{:ok, tunnel_guid}, zone_creatures} ->
        Process.send_after(self(), {:ore_wurm, {:expire, tunnel_guid, @tunnel}}, @tunnel_life_ms)
        send(self(), {:introduce_creature, tunnel_guid})
        Logger.info(
          "[OreWurms] Tunnel #{tunnel_guid} to world #{world_id} opened for #{guid} at #{inspect(tunnel_def.position)} " <>
            "(wurm spawned at #{inspect(spawn_def[:position])}, came up at #{inspect(spawn_def[:ore_wurm][:came_up_at])}, " <>
            "now at #{inspect(wurm.position)})",
          zone_id: state.zone_id
        )
        %{state | zone_creatures: zone_creatures}

      {{:error, reason}, _} ->
        Logger.warning("[OreWurms] Tunnel not spawned: #{inspect(reason)}", zone_id: state.zone_id)
        state
    end
  end

  def wurm_killed(state, _guid, _wurm, _spawn_def), do: state

  @doc """
  Who gathers a wurm that `killer` brought down: the miner who dug it up, not whoever landed the last
  hit (designed, 2026-12-15), so its ore and tunnel cannot be taken by another player. When that
  miner is no longer in the zone, the killer. Anything that is not a wurm: the killer.
  """
  @spec finder(map(), non_neg_integer(), map()) :: non_neg_integer()
  def finder(state, killer, %{ore_wurm: %{dug_up_by: miner}}) when is_integer(miner) do
    if Map.has_key?(state.player_info, miner), do: miner, else: killer
  end

  def finder(_state, killer, _spawn_def), do: killer

  defp tunnel_spot(%{ore_wurm: %{came_up_at: [_, _, _] = at}}), do: at
  defp tunnel_spot(spawn_def), do: spawn_def[:position]

  @doc """
  `guid` used unit `unit_id` (the zone's activation hooks): when it is a tunnel opened for that
  player, it closes and the player goes in. Anything else: nothing.
  """
  @spec tunnel_used(map(), non_neg_integer(), non_neg_integer()) :: map()
  def tunnel_used(state, guid, unit_id) do
    with %{spawn_def: %{wurm_tunnel: %{world_id: world_id, owner: owner}}} <-
           Map.get(state.zone_creatures.creatures, unit_id),
         true <- owner == guid,
         %{connection: conn} <- state.player_info[guid],
         {:ok, location} <- arrival(world_id) do
      Logger.info("[OreWurms] #{guid} enters the Wurm Tunnel (world #{world_id})", zone_id: state.zone_id)
      send(conn, {:teleport_to, location})
      %{state | zone_creatures: Creatures.remove(state.zone_creatures, unit_id)}
    else
      _ -> state
    end
  end

  @doc """
  Where a player arriving in tunnel world `world_id` appears: one of its starts at random, in a
  fresh instance of their own. `{:ok, location}` or `:error`.
  """
  @spec arrival(non_neg_integer(), (list() -> term())) :: {:ok, map()} | :error
  def arrival(world_id, pick \\ &Enum.random/1) do
    with %{starts: [_ | _] = starts, world_zone_id: zone_id} <- Enum.find(tunnels(), &(&1.world_id == world_id)),
         {:ok, location} <- BezgelorProtocol.Teleport.world_location(pick.(starts)) do
      {:ok,
       location
       |> Map.put(:zone_id, zone_id)
       |> Map.put(:instance, %{fresh: true})
       |> Map.put(:source, :wurm_tunnel)}
    else
      _ -> :error
    end
  end

  @escape_rope 67_438
  # The Escape Rope hangs from the roof (`wurm_tunnels.json`): its Creature2 row lets it be used from
  # 30 m (activateSpellMaxRange), more than the usual reach of a unit.
  @rope_reach 30.0

  @doc "May the player of `session` use `unit`, an Escape Rope hanging above them (`Instances.portal_interact/2`)?"
  @spec rope_in_reach?(map(), map()) :: boolean()
  def rope_in_reach?(session, %{creature_id: @escape_rope, position: rope}) do
    case session[:entity] do
      %{position: player} when not is_nil(player) -> BezgelorWorld.Interaction.distance(player, rope) < @rope_reach
      _ -> false
    end
  end

  def rope_in_reach?(_session, _unit), do: false

  @doc """
  A point of a wurm's ProxyLinearAE line (Spew <Ore>: Spell.Caster `proxy_helpers`) is cast by a
  helper standing at the point: the client draws the point's circle on its caster, so cast by the
  wurm all 15 lay under it (a community tester, 2026-12-15). The helper is an invisible spell caster
  with the wurm's faction and level, passive and invulnerable, and goes after #{@helper_life_ms} ms.
  The point is picked at random (`random_point/2`). `{state, helper_guid, point}`, or nil for a cast that
  is not a wurm's point.
  """
  @spec spew_helper(map(), non_neg_integer(), map(), (-> float())) ::
          {map(), non_neg_integer(), {float(), float(), float()}} | nil
  def spew_helper(state, wurm_guid, request, pick \\ &:rand.uniform/0)

  def spew_helper(state, wurm_guid, %{proxy_point: %{position: {_, _, _}}}, pick) do
    with %{entity: %Entity{faction: faction} = wurm, spawn_def: %{ore_wurm: _} = wurm_def} <-
           Map.get(state.zone_creatures.creatures, wurm_guid),
         {{x, y, z}, yaw} = random_point(wurm, pick),
         helper_def = %{
           creature_id: @helper_creature,
           faction1: faction,
           faction2: faction,
           position: [x, y, z],
           rotation: [yaw, 0.0, 0.0],
           display_info: @invisible_display,
           respawn_time_ms: 0,
           stat_overrides: Map.get(wurm_def, :stat_overrides, []),
           ore_wurm_helper: wurm_guid,
           # (no AI tick: it never fights)
           plain: true
         },
         {{:ok, helper}, zone_creatures} <- Creatures.spawn_dynamic(state.zone_creatures, helper_def) do
      zone_creatures =
        Creatures.update(zone_creatures, helper, fn c ->
          c
          |> Map.update(:script_flags, %{passive: true, stationary: true, invulnerable: true}, &Map.merge(&1, %{passive: true, stationary: true, invulnerable: true}))
          |> Map.put(:auto_attack, false)
        end)

      Process.send_after(self(), {:ore_wurm, {:helper_gone, helper}}, @helper_life_ms)
      {%{state | zone_creatures: zone_creatures}, helper, {x, y, z}}
    else
      _ -> nil
    end
  end

  def spew_helper(_state, _wurm_guid, _request, _pick), do: nil

  # Spew's points land at random all around the wurm, #{@spew_near} to #{@spew_far} m out, evenly over
  # the ground between (a community tester, 2026-12-15: retail's were random, all round, up to 12 m;
  # the client's 15 rows place them at fixed spots, 5 to 20 m out, from 90 degrees right to 45 left).
  # At the wurm's height: no terrain is read.
  defp random_point(%Entity{position: {wx, wy, wz}}, pick) do
    yaw = pick.() * 2 * :math.pi()
    distance = :math.sqrt(@spew_near ** 2 + pick.() * (@spew_far ** 2 - @spew_near ** 2))
    {{wx - :math.sin(yaw) * distance, wy, wz - :math.cos(yaw) * distance}, yaw}
  end

  @doc "A wurm or tunnel's time is up (the zone's `{:ore_wurm, msg}`): it goes if it is still there."
  @spec info(map(), term()) :: map()
  def info(state, {:expire, guid, creature_id}) do
    case Map.get(state.zone_creatures.creatures, guid) do
      # A wurm still in a fight stays until it is over.
      %{entity: %Entity{creature_id: ^creature_id}, ai: %{state: :combat}} ->
        Process.send_after(self(), {:ore_wurm, {:expire, guid, creature_id}}, 30_000)
        state

      %{entity: %Entity{creature_id: ^creature_id}} ->
        %{state | zone_creatures: Creatures.remove(state.zone_creatures, guid)}

      _ ->
        state
    end
  end

  def info(state, {:helper_gone, guid}) do
    case Map.get(state.zone_creatures.creatures, guid) do
      %{spawn_def: %{ore_wurm_helper: _}} -> %{state | zone_creatures: Creatures.remove(state.zone_creatures, guid)}
      _ -> state
    end
  end

  # Burst up (`surfaced/2`): it stands once its burrow-up is played.
  def info(state, {:stood_up, guid}) do
    %{state | zone_creatures: Creatures.show_stand_state(state.zone_creatures, guid, 0, 0)}
  end

  def info(state, _msg), do: state

  # Hidden under the ground: shown as the invisible man (CreatureView's `node_display`) and without a
  # nameplate (CreatureView, while it has `:burrowed_display`), with its own display kept for `surfaced/2`.
  defp burrow(c), do: c |> Map.put(:burrowed_display, c.entity.display_info) |> Map.put(:node_display, @invisible_display)

  @doc """
  A unit the zone moved (a ForcedMove): a wurm still under the ground has burst up with its
  Undermine, and is shown with its own display, its nameplate and its burrow-up animation from now on
  (`Creatures.show_burst_up/3`). Anything else is left alone.
  """
  @spec surfaced(map(), non_neg_integer()) :: map()
  def surfaced(state, guid) do
    case Map.get(state.zone_creatures.creatures, guid) do
      %{burrowed_display: display, entity: %{position: position}} when is_integer(display) and display > 0 ->
        # Placed there at once: the ForcedMove's blended move showed the new model at the spawn first,
        # sliding over (a community tester, 2026-12-15).
        zone_creatures =
          state.zone_creatures
          |> Creatures.forced_move(guid, position, System.monotonic_time(:millisecond), blend: false)
          |> Creatures.update(guid, &(&1 |> Map.delete(:burrowed_display) |> came_up_at(position)))
          |> Creatures.show_burst_up(guid, display)

        Process.send_after(self(), {:ore_wurm, {:stood_up, guid}}, @burst_up_ms)

        %{state | zone_creatures: zone_creatures}

      _ ->
        state
    end
  end

  # Where its tunnel opens (`wurm_killed/4`): the spot of its first burst.
  defp came_up_at(%{spawn_def: %{ore_wurm: ore_wurm} = spawn_def} = c, {x, y, z}),
    do: %{c | spawn_def: %{spawn_def | ore_wurm: Map.put(ore_wurm, :came_up_at, [x, y, z])}}

  defp came_up_at(c, _position), do: c

  @doc "Is the wurm still under the ground, waiting to burst up (`surfaced/2`)?"
  @spec burrowed?(map()) :: boolean()
  def burrowed?(creature_state), do: Map.has_key?(creature_state, :burrowed_display)

  # The rotation that faces `entity` from `[x, y, z]` (forward is (-sin yaw, -cos yaw) in x/z, as
  # telegraphs are placed), or nil.
  defp facing([x, _y, z], %Entity{position: {px, _py, pz}}) when px != x or pz != z,
    do: [:math.atan2(-(px - x), -(pz - z)), 0.0, 0.0]

  defp facing(_position, _entity), do: nil

  # The WorldZone the player is in (as the client last said), or nil.
  defp player_zone(state, guid) do
    case state.player_info[guid] do
      %{} = info -> info[:world_zone_id] || Map.get(Map.get(info, :character) || %{}, :world_zone_id)
      _ -> nil
    end
  end
end
