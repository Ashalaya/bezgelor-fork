defmodule BezgelorWorld.Handler.GroupHandler do
  @moduledoc """
  Group (party) messages (NexusForever `WorldServer/Network/Message/Handler/Group/*`,
  which forward to its GroupServer): parsed with
  `BezgelorProtocol.Packets.World.ClientGroup` and run by
  `BezgelorWorld.Group.Manager`. Handlers aren't told their opcode, so there's
  one module per message (`GroupHandler.Invite`, ...), registered in
  `BezgelorWorld.HandlerRegistration`.
  """

  alias BezgelorProtocol.Packets.World.ClientGroup

  require Logger

  @doc false
  # Parse `payload` as `opcode`; run `fun.(character_id, message)` for a player in the world.
  def dispatch(opcode, payload, state, fun) do
    with {:ok, message} <- ClientGroup.read(opcode, payload),
         %{id: cid} when is_integer(cid) <- state.session_data[:character],
         true <- state.session_data[:entity_guid] != nil do
      Logger.debug("[Group] #{opcode} from #{cid}: #{inspect(message)}")
      fun.(cid, message)
    else
      {:error, reason} -> Logger.warning("[Group] Could not parse #{opcode}: #{inspect(reason)}")
      _ -> Logger.debug("[Group] #{opcode} while not in the world")
    end

    {:ok, state}
  end

  @doc false
  def now, do: System.monotonic_time(:millisecond)

  defmodule Invite do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.GroupHandler
    alias BezgelorWorld.Group.Manager

    @impl true
    def handle(payload, state),
      do:
        GroupHandler.dispatch(:client_group_invite, payload, state, fn cid, m ->
          Manager.request(:invite, [cid, m.name, GroupHandler.now()])
        end)
  end

  defmodule InviteResponse do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.GroupHandler
    alias BezgelorWorld.Group.Manager

    @impl true
    def handle(payload, state),
      do:
        GroupHandler.dispatch(:client_group_invite_response, payload, state, fn cid, m ->
          Manager.request(:invite_response, [cid, m.group_id, m.accept])
        end)
  end

  defmodule RequestJoin do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.GroupHandler
    alias BezgelorWorld.Group.Manager

    @impl true
    def handle(payload, state),
      do:
        GroupHandler.dispatch(:client_group_request_join, payload, state, fn cid, m ->
          Manager.request(:request_join, [cid, m.name, GroupHandler.now()])
        end)
  end

  defmodule RequestJoinResponse do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.GroupHandler
    alias BezgelorWorld.Group.Manager

    @impl true
    def handle(payload, state),
      do:
        GroupHandler.dispatch(:client_group_request_join_response, payload, state, fn cid, m ->
          Manager.request(:request_join_response, [cid, m.group_id, m.accept])
        end)
  end

  defmodule Leave do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.GroupHandler
    alias BezgelorWorld.Group.Manager

    @impl true
    def handle(payload, state),
      do:
        GroupHandler.dispatch(:client_group_leave, payload, state, fn cid, m ->
          Manager.request(:leave, [cid, m.group_id, m.disband])
        end)
  end

  defmodule Kick do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.GroupHandler
    alias BezgelorWorld.Group.Manager

    @impl true
    def handle(payload, state),
      do:
        GroupHandler.dispatch(:client_group_kick, payload, state, fn cid, m ->
          Manager.request(:kick, [cid, m.group_id, m.target])
        end)
  end

  defmodule Promote do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.GroupHandler
    alias BezgelorWorld.Group.Manager

    @impl true
    def handle(payload, state),
      do:
        GroupHandler.dispatch(:client_group_promote, payload, state, fn cid, m ->
          Manager.request(:promote, [cid, m.group_id, m.target])
        end)
  end

  defmodule SetRole do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.GroupHandler
    alias BezgelorWorld.Group.Manager

    @impl true
    def handle(payload, state),
      do:
        GroupHandler.dispatch(:client_group_set_role, payload, state, fn cid, m ->
          Manager.request(:set_role, [cid, m.group_id, m.target, m.changed_flag])
        end)
  end

  defmodule FlagsChanged do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.GroupHandler
    alias BezgelorWorld.Group.Manager

    @impl true
    def handle(payload, state),
      do:
        GroupHandler.dispatch(:client_group_flags_changed, payload, state, fn cid, m ->
          Manager.request(:set_flags, [cid, m.group_id, m.flags])
        end)
  end

  defmodule LootRulesChange do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.GroupHandler
    alias BezgelorWorld.Group.Manager

    @impl true
    def handle(payload, state),
      do:
        GroupHandler.dispatch(:client_group_loot_rules_change, payload, state, fn cid, m ->
          Manager.request(:set_loot_rules, [cid, m.group_id, m])
        end)
  end

  defmodule SendReadyCheck do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.GroupHandler
    alias BezgelorWorld.Group.Manager

    @impl true
    def handle(payload, state),
      do:
        GroupHandler.dispatch(:client_group_send_ready_check, payload, state, fn cid, m ->
          Manager.request(:ready_check, [cid, m.group_id, m.message])
        end)
  end

  defmodule Mentor do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.GroupHandler
    alias BezgelorWorld.Group.Manager

    @impl true
    def handle(payload, state),
      do:
        GroupHandler.dispatch(:client_group_mentor, payload, state, fn cid, m ->
          Manager.request(:mentor, [cid, m.group_id, m.target])
        end)
  end

  defmodule CancelMentoring do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.GroupHandler
    alias BezgelorWorld.Group.Manager

    @impl true
    def handle(payload, state),
      do:
        GroupHandler.dispatch(:client_group_cancel_mentoring, payload, state, fn cid, m ->
          Manager.request(:cancel_mentoring, [cid, m.group_id])
        end)
  end

  defmodule CloseMentoringDialog do
    @moduledoc false
    # The "too far apart" countdown's dialog closed; this server sends no countdown
    # (ServerGroupMentorLeftAOI, 0x43A), so there is nothing to do.
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.GroupHandler

    @impl true
    def handle(payload, state),
      do: GroupHandler.dispatch(:client_group_close_mentoring_dialog, payload, state, fn _, _ -> :ok end)
  end

  defmodule MapPing do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.GroupHandler
    alias BezgelorWorld.Group.Manager

    @impl true
    def handle(payload, state),
      do:
        GroupHandler.dispatch(:client_zone_map_ping, payload, state, fn cid, m ->
          Manager.request(:map_ping, [cid, m.position])
        end)
  end

  defmodule MarkUnit do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    alias BezgelorWorld.Handler.GroupHandler
    alias BezgelorWorld.Group.Manager

    @impl true
    def handle(payload, state),
      do:
        GroupHandler.dispatch(:client_group_mark_unit, payload, state, fn cid, m ->
          Manager.request(:mark, [cid, m.marker, m.unit_id])
        end)
  end
end
