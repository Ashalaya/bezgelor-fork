defmodule BezgelorWorld.Zone.Manager do
  @moduledoc """
  Starting the open worlds' zone instances at boot.

  Open worlds with spawn data (NexusForever world database) and the two arkship
  tutorials are started when the server boots, so their scripts, world bosses
  and public events run before anyone arrives. Everything else is started on
  demand: an open world without spawn data when the first player enters it
  (`InstanceSupervisor.get_or_start_instance/3` in world entry), and an
  instanced world (dungeon, expedition, raid: `BezgelorWorld.Instances`) only
  when a group or player enters it, one instance each, stopped again when it
  has been empty for a while (GitHub #54: fully lazy for instances; the open
  worlds stay eager because their world bosses and events live in the zone
  process).
  """

  alias BezgelorWorld.Zone.InstanceSupervisor
  alias BezgelorWorld.Instances.Rules

  require Logger

  # Tutorial arkship worlds that need to be started even without spawn data
  # These are the "Cryo Awakening Protocol" instances where new characters spawn
  @tutorial_worlds [
    {1634, 4844, "Destiny (Dominion Tutorial)"},
    {1537, 4813, "Gambler's Ruin (Exile Tutorial)"}
  ]

  # Maximum concurrent zone starts - scales with CPU cores (minimum 20 for 4-core, up to 50 for 8+ cores)
  @max_concurrent_zone_starts max(20, min(50, System.schedulers_online() * 5))

  @doc """
  Start the open worlds' zone instances (instance 1) concurrently: the worlds
  with spawn data that aren't instanced, and the tutorials.
  """
  @spec initialize_zones() :: :ok
  def initialize_zones do
    spawn_zones = Enum.reject(BezgelorData.Store.get_all_spawn_zones(), &Rules.instanced?(&1.world_id))
    # Every zone reads the datacubes the capture lacks as it loads; build them once, here, not in each.
    BezgelorWorld.Lore.DatacubeSpawns.warm()
    Logger.info("Starting #{length(spawn_zones)} spawn zones asynchronously...")

    spawn_started =
      spawn_zones
      |> Task.async_stream(&start_spawn_zone/1,
        max_concurrency: @max_concurrent_zone_starts,
        timeout: 30_000,
        on_timeout: :kill_task
      )
      |> Enum.reduce(0, fn
        {:ok, 1}, acc ->
          acc + 1

        {:ok, 0}, acc ->
          acc

        {:exit, reason}, acc ->
          Logger.warning("Zone start task crashed: #{inspect(reason)}")
          acc
      end)

    tutorial_started = start_tutorial_zones()
    total = spawn_started + tutorial_started

    Logger.info(
      "Initialized #{total} zone instances (#{spawn_started} spawn zones + #{tutorial_started} tutorial zones)"
    )

    :ok
  rescue
    # BezgelorData may not be started yet, or no zones defined
    error ->
      Logger.warning("Failed to initialize zones: #{inspect(error)}")
      :ok
  end

  defp start_spawn_zone(zone_data) do
    zone_id = zone_data.world_id

    zone =
      case BezgelorData.get_zone(zone_id) do
        {:ok, z} -> z
        :error -> %{id: zone_id, name: zone_data.zone_name}
      end

    case InstanceSupervisor.start_instance(zone_id, 1, zone) do
      {:ok, _pid} ->
        Logger.debug("Started zone instance: zone=#{zone_id} (#{zone_data.zone_name})")
        1

      {:error, reason} ->
        Logger.warning("Failed to start zone #{zone_id}: #{inspect(reason)}")
        0
    end
  end

  defp start_tutorial_zones do
    @tutorial_worlds
    |> Enum.map(fn {world_id, zone_id, name} ->
      zone = %{id: zone_id, world_id: world_id, name: name, is_tutorial: true}

      case InstanceSupervisor.start_instance(world_id, 1, zone) do
        {:ok, _pid} ->
          Logger.info("Started tutorial zone: world=#{world_id} zone=#{zone_id} (#{name})")
          1

        {:error, reason} ->
          Logger.warning("Failed to start tutorial zone #{name}: #{inspect(reason)}")
          0
      end
    end)
    |> Enum.sum()
  end
end
