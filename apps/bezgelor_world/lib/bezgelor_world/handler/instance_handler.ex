defmodule BezgelorWorld.Handler.InstanceHandler do
  @moduledoc """
  The instance family's client messages (`BezgelorProtocol.Packets.World.ClientInstance`):
  the instance settings dialog, resets, `/raidinfo` and leaving a pending
  removal, handled by `BezgelorWorld.Instances` in the player's connection.
  NexusForever has models but no handlers for them. One module per message
  (handlers aren't told their opcode), registered in
  `BezgelorWorld.HandlerRegistration`.
  """

  alias BezgelorProtocol.Packets.World.ClientInstance

  require Logger

  @doc false
  def read(opcode, payload, state, fun) do
    case ClientInstance.read(opcode, payload) do
      {:ok, message} ->
        Logger.debug("[Instance] #{opcode} from #{state.session_data[:character_name]}: #{inspect(message)}")
        fun.(message)

      {:error, reason} ->
        Logger.warning("[Instance] could not parse #{opcode}: #{inspect(reason)}")
        {:ok, state}
    end
  end

  @doc false
  def reply([], state), do: {:ok, state}
  def reply(packets, state), do: {:reply_multi_world_encrypted, packets, state}

  defmodule SetSettings do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.InstanceHandler

    @impl true
    def handle(payload, state) do
      InstanceHandler.read(:client_set_instance_settings, payload, state, fn message ->
        {packets, state} = BezgelorWorld.Instances.set_settings(state, message)
        InstanceHandler.reply(packets, state)
      end)
    end
  end

  defmodule ClosedSettings do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.InstanceHandler

    @impl true
    def handle(payload, state) do
      InstanceHandler.read(:client_closed_instance_settings, payload, state, fn _message ->
        {:ok, BezgelorWorld.Instances.closed_settings(state)}
      end)
    end
  end

  defmodule ResetSingle do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.InstanceHandler

    @impl true
    def handle(payload, state) do
      InstanceHandler.read(:client_reset_single_instance, payload, state, fn message ->
        packets = BezgelorWorld.Instances.reset(state, {:portal, message.instance_portal_unit_id})
        InstanceHandler.reply(packets, state)
      end)
    end
  end

  defmodule ResetAll do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.InstanceHandler

    @impl true
    def handle(payload, state) do
      InstanceHandler.read(:client_reset_instances, payload, state, fn _message ->
        # No reply: ServerInstanceResetResult/Failed raise OnInstanceResetResult,
        # which the stock InstanceSettings addon handles only after its dialog
        # has been opened (`self.wndMain` is nil before that, line 173).
        _packets = BezgelorWorld.Instances.reset(state, :all)
        {:ok, state}
      end)
    end
  end

  defmodule RaidInfo do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.InstanceHandler

    @impl true
    def handle(payload, state) do
      InstanceHandler.read(:client_raid_info_request, payload, state, fn _message ->
        case state.session_data[:character_id] do
          nil -> {:ok, state}
          cid -> InstanceHandler.reply(BezgelorWorld.Instances.raid_info(cid), state)
        end
      end)
    end
  end

  defmodule LeavePending do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.InstanceHandler
    require Logger

    @impl true
    def handle(payload, state) do
      InstanceHandler.read(:client_leave_pending_removal_instance, payload, state, fn _message ->
        with cid when is_integer(cid) <- state.session_data[:character_id],
             {:error, reason} <- BezgelorWorld.Instances.leave_pending(cid) do
          Logger.warning("[Instance] #{state.session_data[:character_name]} leave-now refused: #{inspect(reason)}")
        end

        {:ok, state}
      end)
    end
  end
end
