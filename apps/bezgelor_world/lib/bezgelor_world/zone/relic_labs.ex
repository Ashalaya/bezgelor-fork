defmodule BezgelorWorld.Zone.RelicLabs do
  @moduledoc """
  Omni-Plasm Laboratories: the relic hunter's Wurm Tunnel. A Relic Security Probe sent out by an
  active relic node (`BezgelorWorld.Zone.ActiveRelicNodes`) leaves, when killed, an Omni-Plasm
  Laboratory Teleporter on its active node's spot; it takes the gatherer into a solo instance full
  of relic nodes of the tier, with a timer.

  ## What retail had (the evidence)

    * Creature2 69320 "Omniplasm Laboratory Teleporter - Relic Hunter Epic" (faction 219), activate
      spell 78355 "Relic Hunter Buff": the twin of the Wurm Tunnel's Spelunker 39229 (a 121 s buff,
      a RavelSignal, the unit's despawn, Activate).
    * One laboratory world per relic tier (World.tbl, type 10): `Map\\RelicMicroAlgoroc` 3262
      (Standard), `AcceleratedOmniplasmLab` 3284, `AdvancedOmniplasmLab` 3300,
      `DynamicOmniplasmLab` 3301 and `KineticOmniplasmLab` 3302; WorldZone 4701 "Omni-Plasm
      Laboratory"; one WorldLocation2 each (49314, 49438, 49456, 49464, 49479). No Frosted one.
    * The laboratories' own nodes: "<Tier> Relic Node" 68954, 69458, 69460, 69462, 69467
      (TradeskillHarvestingInfo 194-198) and "Active <Tier> Relic Node" 68975, 69459, 69461, 69463,
      69469 (84-88, the open world's active nodes' infos).
    * Hazard 252 "Timer": "Harvest as many relic nodes as you can before time runs out!", 119 s.
    * The Jabbithole archive (as Datacube shows it) saw the teleporter in every relic zone, always
      exactly on an active relic node's spot and almost always within a few metres of a Relic
      Security Probe (e.g. https://datacube.nexus/#/creatures/30255); and saw the laboratories'
      nodes, 30 to 49 plain spots and 7 to 10 active ones in each (`relic_labs.json`).
    * A retail guide (Steam guide 701431567): an Eldan defence system may activate; once destroyed,
      it opens a portal to an Eldan relic facility full of relic nodes, for about two minutes.

  ## What is designed (docs/design/designed-values.md, "Omni-Plasm Laboratories")

    * The teleporter opens whenever a probe is killed, for the player who gathered the node (the
      killer when that player has left the zone), on the active node's spot, and stays
      `@teleporter_life_ms` or until used. The probe comes from 15 % of the 7 % active nodes, so
      about 1 % of gathered relic nodes open a laboratory, as about 1 % of mining nodes give a wurm.
    * The laboratory is that of the node's tier (Frosted Kinetic: none).
    * The client has no way out of a laboratory (no exit unit, no InstancePortal): when the timer
      runs out the nodes left go and the player is sent back to where they came in
      (`BezgelorWorld.Scripts.RelicLab`).
    * The nodes' health (`relic_labs.json`): 2 to 5 steps of the open-world node of the tier.

  The zone calls `probe_killed/4` from `ActiveRelicNodes.killed/3`, `teleporter_used/3` from its
  activation hooks; the teleporter's time is up through `ActiveRelicNodes.info/2`.
  """

  alias BezgelorCore.Entity
  alias BezgelorWorld.Zone.Creatures

  require Logger

  @teleporter 69_320
  @teleporter_faction 219
  @teleporter_life_ms 120_000
  @file_name "relic_labs.json"

  @doc "The teleporter's creature id."
  def teleporter_creature, do: @teleporter

  @doc "How long a teleporter stays, in ms (designed)."
  def teleporter_life_ms, do: @teleporter_life_ms

  @doc """
  The laboratories of `relic_labs.json`: `[%{tier, world_id, world_zone_id, starts, node_ids}]`.
  """
  @spec labs() :: [map()]
  def labs do
    case :persistent_term.get({__MODULE__, :labs}, nil) do
      nil ->
        labs = load()
        :persistent_term.put({__MODULE__, :labs}, labs)
        labs

      labs ->
        labs
    end
  end

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    with {:ok, body} <- File.read(path),
         {:ok, %{"labs" => labs} = doc} <- Jason.decode(body) do
      spawns = doc["spawns"] || []

      for l <- labs do
        %{
          tier: l["tier"],
          world_id: l["world_id"],
          world_zone_id: l["world_zone_id"],
          starts: l["starts"] || [],
          node_ids:
            for(
              s <- spawns,
              s["world_id"] == l["world_id"],
              s["entity_type"] == 5,
              uniq: true,
              do: s["creature_id"]
            )
        }
      end
    else
      error ->
        Logger.warning("[RelicLabs] No laboratory data (#{path}): #{inspect(error)}")
        []
    end
  end

  @doc "The laboratory of relic tier `tier`, or nil."
  @spec lab_for_tier(pos_integer() | nil) :: map() | nil
  def lab_for_tier(tier), do: Enum.find(labs(), &(&1.tier == tier))

  @doc "Is `world_id` an Omni-Plasm Laboratory's world?"
  @spec lab_world?(non_neg_integer() | nil) :: boolean()
  def lab_world?(world_id), do: Enum.any?(labs(), &(&1.world_id == world_id))

  @doc "The creature ids of the nodes `relic_labs.json` places in laboratory world `world_id`."
  @spec node_ids(non_neg_integer() | nil) :: [non_neg_integer()]
  def node_ids(world_id) do
    case Enum.find(labs(), &(&1.world_id == world_id)) do
      nil -> []
      lab -> lab.node_ids
    end
  end

  @doc """
  A Relic Security Probe was killed by `killer` (`ActiveRelicNodes.killed/3`): the teleporter to
  the laboratory of its tier opens on its active node's spot, for the player who gathered the node
  (the killer when that player has left the zone). A probe of a tier without a laboratory (the
  Frosted one): nothing.
  """
  @spec probe_killed(map(), non_neg_integer(), Entity.t(), map()) :: map()
  def probe_killed(state, killer, %Entity{} = probe, %{relic_probe: %{tier: tier} = relic_probe}) do
    case lab_for_tier(tier) do
      %{world_id: world_id} ->
        guid = finder(state, killer, relic_probe)

        teleporter_def = %{
          creature_id: @teleporter,
          position: relic_probe[:at] || Tuple.to_list(probe.position),
          rotation: [0.0, 0.0, 0.0],
          entity_type: 0,
          faction1: @teleporter_faction,
          faction2: @teleporter_faction,
          respawn_time_ms: 0,
          only_for: guid,
          relic_lab: %{world_id: world_id, owner: guid}
        }

        open(state, teleporter_def)

      nil ->
        state
    end
  end

  def probe_killed(state, _killer, _probe, _spawn_def), do: state

  defp open(state, teleporter_def) do
    case Creatures.spawn_dynamic(state.zone_creatures, teleporter_def) do
      {{:ok, guid}, zone_creatures} ->
        Process.send_after(
          self(),
          {:active_relic, {:expire, guid, @teleporter}},
          @teleporter_life_ms
        )

        send(self(), {:introduce_creature, guid})

        Logger.info(
          "[RelicLabs] Teleporter #{guid} to world #{teleporter_def.relic_lab.world_id} opened for " <>
            "#{teleporter_def.only_for} at #{inspect(teleporter_def.position)}",
          zone_id: state.zone_id
        )

        %{state | zone_creatures: zone_creatures}

      {{:error, reason}, _} ->
        Logger.warning("[RelicLabs] Teleporter not spawned: #{inspect(reason)}",
          zone_id: state.zone_id
        )

        state
    end
  end

  @doc "Who the teleporter opens for: the node's gatherer while in the zone, else the killer."
  @spec finder(map(), non_neg_integer(), map()) :: non_neg_integer()
  def finder(state, killer, %{gatherer: gatherer}) when is_integer(gatherer) do
    if Map.has_key?(state.player_info, gatherer), do: gatherer, else: killer
  end

  def finder(_state, killer, _relic_probe), do: killer

  @doc """
  `guid` used unit `unit_id` (the zone's activation hooks): when it is a teleporter opened for that
  player, it closes and the player goes in. Anything else: nothing.
  """
  @spec teleporter_used(map(), non_neg_integer(), non_neg_integer()) :: map()
  def teleporter_used(state, guid, unit_id) do
    with %{spawn_def: %{relic_lab: %{world_id: world_id, owner: owner}}} <-
           Map.get(state.zone_creatures.creatures, unit_id),
         true <- owner == guid,
         %{connection: conn} <- state.player_info[guid],
         {:ok, location} <- arrival(world_id) do
      Logger.info("[RelicLabs] #{guid} enters the Omni-Plasm Laboratory (world #{world_id})",
        zone_id: state.zone_id
      )

      send(conn, {:teleport_to, location})
      %{state | zone_creatures: Creatures.remove(state.zone_creatures, unit_id)}
    else
      _ -> state
    end
  end

  @doc """
  Where a player arriving in laboratory world `world_id` appears: its start, in a fresh instance of
  their own. `{:ok, location}` or `:error`.
  """
  @spec arrival(non_neg_integer(), (list() -> term())) :: {:ok, map()} | :error
  def arrival(world_id, pick \\ &Enum.random/1) do
    with %{starts: [_ | _] = starts, world_zone_id: zone_id} <-
           Enum.find(labs(), &(&1.world_id == world_id)),
         {:ok, location} <- BezgelorProtocol.Teleport.world_location(pick.(starts)) do
      {:ok,
       location
       |> Map.put(:zone_id, zone_id)
       |> Map.put(:instance, %{fresh: true})
       |> Map.put(:source, :relic_lab)}
    else
      _ -> :error
    end
  end
end
