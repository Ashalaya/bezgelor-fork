defmodule BezgelorProtocol.Handler.WorldAuthHandler do
  @moduledoc """
  Handler for ClientHelloRealm packets on the world server (port 24000).

  This handler validates session keys issued by the realm server
  and updates the encryption key for subsequent packets.

  ## Authentication Flow

  1. Parse ClientHelloRealm with session key
  2. Look up account by email + session key
  3. Update encryption to use session-key-derived key
  4. Wait for client to send ClientCharacterList (handled separately)

  On a test world (`BezgelorProtocol.Handoff.client?/0`) a key this world does not know is
  offered to live instead (`BezgelorProtocol.Handoff.Entry.redeem/1`): the player chose this
  realm on live's Change Realm. Everywhere else nothing changes.

  Note: Character list is NOT sent here. The client will request it
  via ClientCharacterList packet, which is handled by CharacterListHandler.
  """

  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.Packets.World.ClientHelloRealm
  alias BezgelorProtocol.PacketReader
  alias BezgelorCrypto.PacketCrypt
  alias BezgelorDb.Accounts
  alias BezgelorProtocol.Handoff

  require Logger

  @impl true
  def handle(payload, state) do
    reader = PacketReader.new(payload)

    case ClientHelloRealm.read(reader) do
      {:ok, packet, _reader} ->
        state = put_in(state.session_data[:email], packet.email)
        process_auth(packet, state)

      {:error, reason} ->
        Logger.warning("Failed to parse ClientHelloRealm: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp process_auth(packet, state) do
    with {:ok, account} <- validate_session(packet, state),
         :ok <- check_suspension(account) do
      # Store account in session
      state = put_in(state.session_data[:account_id], account.id)

      # So a ban, closure or password reset finds this connection at character select too
      if Process.whereis(BezgelorWorld.AccountConnections),
        do: Registry.register(BezgelorWorld.AccountConnections, account.id, nil)

      # CRITICAL: Update encryption key to use session key
      # This matches NexusForever's SetEncryptionKey(helloRealm.SessionKey)
      # All subsequent packets will use this new encryption key
      new_key = PacketCrypt.key_from_ticket(packet.session_key)
      new_encryption = PacketCrypt.new(new_key)
      state = %{state | encryption: new_encryption}

      # Set account metadata for log tracing
      Logger.metadata(account: packet.email)

      Logger.info(
        "World auth successful for account #{account.id} (#{packet.email}), " <>
          "switched to session-based encryption"
      )

      # Don't send character list here - wait for ClientCharacterList request
      # This matches NexusForever's flow
      {:ok, state}
    else
      {:error, reason} ->
        Logger.warning("World authentication failed: #{inspect(reason)}")

        Bezgelor.Events.emit(:session_login_failed, %{
          server: :world,
          reason: reason,
          email_hash: is_binary(packet.email) && Bezgelor.Events.Ip.hash_value(packet.email),
          ip: state.session_data[:client_ip]
        })

        {:error, reason}
    end
  end

  # A ban or suspension refuses the world too, not only the login and realm servers: a session key
  # issued before the suspension (or on another node) must not let the account in.
  defp check_suspension(account) do
    case Accounts.check_suspension(account) do
      :ok -> :ok
      {:error, :account_banned} -> {:error, :account_banned}
      {:error, {:account_suspended, _days}} -> {:error, :account_suspended}
    end
  end

  defp validate_session(packet, state) do
    # The client sends raw bytes; the database holds the stored (hex) form.
    session_key_hex = Accounts.encode_session_key(packet.session_key)

    # Use atomic validation that checks email + session_key + account_id together
    # to prevent race conditions between session lookup and account ID verification
    case Accounts.validate_session_key_with_account(packet.email, session_key_hex, packet.account_id) do
      {:error, :session_not_found} ->
        if Handoff.client?() do
          # A test world: a key it does not know may be one live issued for the switch here.
          Handoff.Entry.redeem(packet, state.session_data[:client_ip])
        else
          Logger.debug("Invalid session for email: #{packet.email}")
          {:error, :invalid_session}
        end

      {:error, :session_expired} ->
        Logger.info("Session expired for email: #{packet.email}")
        {:error, :session_expired}

      {:error, :account_mismatch} ->
        Logger.warning("Account ID mismatch for email: #{packet.email}")
        {:error, :account_mismatch}

      {:ok, account} ->
        {:ok, account}
    end
  end
end
