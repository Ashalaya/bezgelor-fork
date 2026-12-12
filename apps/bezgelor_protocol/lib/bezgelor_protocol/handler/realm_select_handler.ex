defmodule BezgelorProtocol.Handler.RealmSelectHandler do
  @moduledoc """
  Handler for ClientRealmSelect packets.

  Called when the player selects a realm from the realm list dialog.

  ## Packet Structure

  ```
  realm_id : uint32 - ID of the selected realm
  ```

  ## Behavior

  1. If same realm selected → ignore (client crashes otherwise)
  2. If target realm offline → ignore with warning
  3. If the target realm's row names a `required_permission` the account does not hold for that
     realm (Arboria's `testing.enter`; `BezgelorDb.Realms.entry_allowed?/2`) → refuse: no key is
     issued, a warning is logged and the refusal is audited (`realm.entry_denied`, collapsed per
     minute). The player is told in game with a ServerRealmBroadcast to this session (medium tier:
     "<realm> is open to testers only."), so the select gets an answer and the client stays on the
     realm list
  4. A banned or suspended account is refused before a key is issued (any realm)
  3. If target realm online → generate new session key, send ServerNewRealm

  On a test world (`BezgelorProtocol.Handoff.client?/0`) the live realm is the exception: its
  key can only come from live, so live issues it (`BezgelorProtocol.Handoff.Entry.return/1`)
  and the player goes back exactly as after any switch.
  """

  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.{ServerNewRealm, ServerRealmBroadcast}
  alias BezgelorDb.Accounts
  alias BezgelorDb.Realms
  alias BezgelorProtocol.Handoff

  require Logger

  @impl true
  def handle(payload, state) do
    # Read the realm ID from the packet
    reader = PacketReader.new(payload)

    case PacketReader.read_uint32(reader) do
      {:ok, realm_id, _reader} ->
        handle_realm_select(realm_id, state)

      {:error, reason} ->
        Logger.warning("RealmSelectHandler: failed to read realm_id - #{inspect(reason)}")
        {:ok, state}
    end
  end

  defp handle_realm_select(realm_id, state) do
    current_realm_id = BezgelorCore.Realm.id()

    if realm_id == current_realm_id do
      # Same realm selected (or clicked back) - ignore per NexusForever:
      # "clicking back or selecting the current realm also triggers this packet,
      # client crashes if we don't ignore it"
      Logger.debug("RealmSelectHandler: same realm selected (#{realm_id}), ignoring")
      {:ok, state}
    else
      # Different realm selected - look up from database
      case Realms.get_realm(realm_id) do
        nil ->
          Logger.warning("RealmSelectHandler: realm #{realm_id} not found in database")
          {:ok, state}

        realm ->
          account_id = get_in(state.session_data, [:account_id])

          if Realms.entry_allowed?(realm, account_id) do
            handle_realm_transfer(realm, state)
          else
            refuse_entry(realm, account_id, state)
          end
      end
    end
  end

  defp handle_realm_transfer(realm, state) do
    if realm.online do
      account_id = get_in(state.session_data, [:account_id])

      if Handoff.home_realm?(realm.id) do
        return_to_live(realm, account_id, state)
      else
        # A fresh session key for the target realm, stored in the form the world checks.
        case issue_session_key(account_id) do
          {:ok, session_key} ->
            send_new_realm(realm, session_key, state)

          {:error, reason}
          when reason == :account_banned or
                 (is_tuple(reason) and elem(reason, 0) == :account_suspended) ->
            Logger.warning(
              "RealmSelectHandler: realm '#{realm.name}' (#{realm.id}) refused for account " <>
                "#{account_id}: #{inspect(reason)}"
            )

            {:ok, state}

          {:error, reason} ->
            Logger.error("RealmSelectHandler: failed to update session key - #{inspect(reason)}")
            {:ok, state}
        end
      end
    else
      Logger.warning("RealmSelectHandler: realm '#{realm.name}' (#{realm.id}) is offline")
      {:ok, state}
    end
  end

  # The realm's entry gate (Arboria): the account lacks its required permission.
  defp refuse_entry(realm, account_id, state) do
    Logger.warning(
      "RealmSelectHandler: realm '#{realm.name}' (#{realm.id}) refused for account " <>
        "#{inspect(account_id)}: lacks #{realm.required_permission}"
    )

    BezgelorDb.Authorization.log_realm_refusal(
      account_id,
      realm.id,
      realm.required_permission,
      "realm_select"
    )

    # The client has no other answer to a select, so the refusal is said in game: a medium-tier
    # realm broadcast to this session only (centre-screen notice and a chat line).
    packet = ServerRealmBroadcast.new(:medium, "#{realm.name} is open to testers only.")
    {:ok, writer} = ServerRealmBroadcast.write(packet, PacketWriter.new())
    {:reply_world_encrypted, :server_realm_broadcast, PacketWriter.to_binary(writer), state}
  end

  # A test world sends the player back to live: live issues the key (handoff `return`).
  defp return_to_live(realm, account_id, state) do
    case Handoff.Entry.return(account_id) do
      {:ok, live_realm, session_key} ->
        send_new_realm(live_realm, session_key, state)

      {:error, reason} ->
        Logger.warning(
          "RealmSelectHandler: return to '#{realm.name}' (#{realm.id}) refused for account " <>
            "#{account_id}: #{inspect(reason)}"
        )

        {:ok, state}
    end
  end

  defp issue_session_key(nil), do: {:error, :no_account}

  # A player banned or suspended while connected is not sent anywhere with a fresh key.
  defp issue_session_key(account_id) do
    case Accounts.get_by_id(account_id) do
      nil ->
        {:error, :account_not_found}

      account ->
        with :ok <- Accounts.check_suspension(account), do: Accounts.issue_session_key(account)
    end
  end

  defp send_new_realm(realm, session_key, state) do
    Logger.info(
      "RealmSelectHandler: sending transfer to realm '#{realm.name}' (#{realm.id}) " <>
        "at #{realm.address}:#{realm.port}"
    )

    # Build ServerNewRealm packet
    packet = ServerNewRealm.from_realm(realm, session_key)

    # Encode and send
    writer = PacketWriter.new()
    {:ok, writer} = ServerNewRealm.write(packet, writer)
    data = PacketWriter.to_binary(writer)

    {:reply_world_encrypted, :server_new_realm, data, state}
  end
end
