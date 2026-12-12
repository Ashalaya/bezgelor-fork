defmodule BezgelorWorld.Handler.LootHandler do
  @moduledoc """
  Loot messages (`BezgelorProtocol.Packets.World.ClientLoot`), forwarded to the
  player's zone instance (`BezgelorWorld.Zone.Loot`). NexusForever defines
  these messages but handles none. One module per message (handlers aren't
  told their opcode), registered in `BezgelorWorld.HandlerRegistration`.
  """

  alias BezgelorProtocol.Packets.World.ClientLoot
  alias BezgelorProtocol.TrustChecks
  alias BezgelorWorld.Zone.Instance

  require Logger

  @doc false
  def dispatch(opcode, payload, state, to_request) do
    with {:ok, message} <- ClientLoot.read(opcode, payload),
         world_id when not is_nil(world_id) <- state.session_data[:world_id],
         guid when not is_nil(guid) <- state.session_data[:entity_guid] do
      Logger.debug("[Loot] #{opcode} from #{guid}: #{inspect(message)}")
      Instance.loot({world_id, state.session_data[:instance_id] || 1}, guid, to_request.(message))
      {:ok, message}
    else
      {:error, reason} ->
        Logger.warning("[Loot] Could not parse #{opcode}: #{inspect(reason)}")
        :error

      _ ->
        Logger.debug("[Loot] #{opcode} while not in the world")
        :error
    end
  end

  # The client asks for a cash pickup every frame until the grant arrives (FUN_140459330 sends it from
  # the unit update and marks nothing as pending). A pickup already sent to the zone is remembered for
  # `loot_repeat_ms`, per zone instance, unit and loot id.
  @asked :loot_asked
  # A client that names ever new loot ids starts the memory again rather than growing it.
  @asked_max 64

  @doc false
  def repeat?(payload, %{session_data: session}) do
    with {:ok, %{loot_unit_id: loot_id}} <- ClientLoot.read(:client_loot_item, payload),
         %{} = asked <- session[@asked],
         at when is_integer(at) <- asked[asked_key(session, loot_id)] do
      System.monotonic_time(:millisecond) - at < repeat_ms()
    else
      _ -> false
    end
  end

  # Only a request that was sent on is remembered, so repeats don't stretch the window. Entries past it
  # are dropped here, and the map never holds more than @asked_max.
  @doc false
  def asked(%{session_data: session} = state, loot_id) do
    now = System.monotonic_time(:millisecond)
    window = repeat_ms()
    recent = for {key, at} <- session[@asked] || %{}, now - at < window, into: %{}, do: {key, at}
    recent = if map_size(recent) < @asked_max, do: recent, else: %{}
    put_in(state.session_data[@asked], Map.put(recent, asked_key(session, loot_id), now))
  end

  defp asked_key(session, loot_id),
    do: {session[:world_id], session[:instance_id] || 1, session[:entity_guid], loot_id}

  defp repeat_ms, do: TrustChecks.rate_limit().loot_repeat_ms

  defmodule LootItem do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.LootHandler

    @impl true
    def repeat?(payload, state), do: LootHandler.repeat?(payload, state)

    @impl true
    def handle(payload, state) do
      case LootHandler.dispatch(:client_loot_item, payload, state, &{:loot_item, &1.loot_unit_id}) do
        {:ok, %{loot_unit_id: loot_id}} -> {:ok, LootHandler.asked(state, loot_id)}
        :error -> {:ok, state}
      end
    end
  end

  defmodule Vacuum do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.LootHandler

    @impl true
    def handle(payload, state) do
      LootHandler.dispatch(:client_loot_vacuum, payload, state, fn _ -> :vacuum end)
      {:ok, state}
    end
  end

  defmodule RollAction do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.LootHandler

    @impl true
    def handle(payload, state) do
      LootHandler.dispatch(:client_loot_roll_action, payload, state, &{:roll, &1.loot_unit_id, &1.action})
      {:ok, state}
    end
  end

  defmodule AssignMaster do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.LootHandler

    @impl true
    def handle(payload, state) do
      LootHandler.dispatch(:client_loot_assign_master, payload, state, &{:assign, &1.loot_unit_id, &1.character_id})
      {:ok, state}
    end
  end
end
