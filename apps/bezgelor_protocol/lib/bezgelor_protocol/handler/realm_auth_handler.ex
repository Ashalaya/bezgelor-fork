defmodule BezgelorProtocol.Handler.RealmAuthHandler do
  @moduledoc """
  Handler for ClientHelloAuth packets on the realm server (port 23115).

  This handler validates game tokens issued by the STS server
  and provides realm information for world server connection.

  ## Authentication Flow

  1. Parse ClientHelloAuth (realm variant) with game token
  2. Validate build version (must be 16042)
  3. Redeem the game token (single use; expires after `:game_token_ttl_seconds`, issue #105)
  4. Check account suspension status
  5. Select an online realm
  6. Generate session key for world server
  7. Send ServerAuthAccepted, ServerRealmMessages, ServerRealmInfo

  ServerRealmMessages carries the titles of the active login notices, which the client lists
  at character select (`BezgelorProtocol.Notices`, docs/design/login-notices.md).
  """

  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.Packets.Realm.{
    ClientHelloAuth,
    ServerAuthAccepted,
    ServerAuthDenied,
    ServerRealmMessages,
    ServerRealmInfo
  }

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorDb.Accounts

  require Logger

  @expected_build 16042

  @impl true
  def handle(payload, state) do
    reader = PacketReader.new(payload)

    case ClientHelloAuth.read(reader) do
      {:ok, packet, _reader} ->
        state = put_in(state.session_data[:email], packet.email)
        process_auth(packet, state)

      {:error, reason} ->
        Logger.warning("Failed to parse ClientHelloAuth (realm): #{inspect(reason)}")
        response = build_denial(:unknown)
        {:reply_encrypted, :server_auth_denied_realm, encode_packet(response), state}
    end
  end

  defp process_auth(packet, state) do
    case validate_build(packet.build) do
      :ok ->
        authenticate(packet, state)

      {:error, reason} ->
        Logger.warning("Build version mismatch: expected #{@expected_build}, got #{packet.build}")
        response = build_denial(reason)
        {:reply_encrypted, :server_auth_denied_realm, encode_packet(response), state}
    end
  end

  # The login notices for the character select box. A notice problem never blocks a login.
  defp realm_messages(account_id) do
    packet = BezgelorProtocol.Notices.realm_messages(BezgelorDb.Notices.active())

    if packet.messages != [] do
      Logger.debug("[Notices] #{length(packet.messages)} realm messages for account #{account_id}")
      :telemetry.execute([:bezgelor, :notice, :realm_messages], %{count: length(packet.messages)}, %{})
    end

    packet
  rescue
    e ->
      Logger.warning("[Notices] realm messages skipped: #{Exception.message(e)}")
      %ServerRealmMessages{messages: []}
  end

  defp validate_build(@expected_build), do: :ok
  defp validate_build(_), do: {:error, :version_mismatch}

  defp authenticate(packet, state) do
    # Convert game token bytes to hex for database lookup
    game_token_hex = Base.encode16(packet.game_token)

    with {:ok, account} <- lookup_account(packet.email, game_token_hex),
         :ok <- check_suspension(account),
         {:ok, realm} <- get_realm_config(),
         {:ok, session_key} <- generate_session_key(account) do
      # Build responses
      accepted = %ServerAuthAccepted{}
      messages = realm_messages(account.id)
      realm_info = build_realm_info(account, realm, session_key)

      # Update session data
      state = put_in(state.session_data[:account_id], account.id)
      state = put_in(state.session_data[:session_key], session_key)

      # Send multiple encrypted responses
      responses = [
        {:server_auth_accepted_realm, encode_packet(accepted)},
        {:server_realm_messages, encode_packet(messages)},
        {:server_realm_info, encode_packet(realm_info)}
      ]

      {:reply_multi_encrypted, responses, state}
    else
      {:error, reason} ->
        Logger.warning("Realm authentication failed: #{inspect(reason)}")

        Bezgelor.Events.emit(:session_login_failed, %{
          server: :realm,
          reason: reason,
          email_hash: packet.email && Bezgelor.Events.Ip.hash_value(packet.email),
          ip: state.session_data[:client_ip]
        })

        {result, days} = denial_from_reason(reason)
        response = build_denial(result, days)
        {:reply_encrypted, :server_auth_denied_realm, encode_packet(response), state}
    end
  end

  # Redeeming spends the token in the same UPDATE that checks it (issue #105): a token is
  # single-use and expires after :game_token_ttl_seconds.
  #
  # A ban or suspension ends the account's game token (Accounts.clear_login_values/1), so the
  # token of a banned player no longer redeems. A refused token on a banned or suspended account
  # is answered with the ban, not "invalid token", so the player is told why. Only a suspension
  # in force is told apart: an unknown account and one in good standing get the same answer.
  defp lookup_account(email, game_token) do
    case Accounts.consume_game_token(email, game_token) do
      {:ok, account} -> {:ok, account}
      {:error, reason} -> suspension_or(email, {:error, reason})
    end
  end

  defp suspension_or(email, refusal) when is_binary(email) do
    case Accounts.get_by_email(email) do
      nil ->
        refusal

      account ->
        case check_suspension(account) do
          :ok -> refusal
          suspended -> suspended
        end
    end
  end

  defp suspension_or(_email, refusal), do: refusal

  defp check_suspension(account) do
    case Accounts.check_suspension(account) do
      :ok -> :ok
      {:error, :account_banned} -> {:error, :account_banned}
      {:error, {:account_suspended, days}} -> {:error, {:account_suspended, days}}
    end
  end

  defp get_realm_config do
    # Get realm info from config instead of database
    world_config = Application.get_all_env(:bezgelor_world)

    realm = %{
      # The configured name with the instance label ("Bezgelor - Testing"), as in the realm list.
      name: BezgelorCore.Realm.display_name(),
      address: Keyword.get(world_config, :public_address, "127.0.0.1"),
      port: Keyword.get(world_config, :port, 24000),
      type: Application.get_env(:bezgelor_realm, :realm_type, :pve),
      flags: Application.get_env(:bezgelor_realm, :realm_flags, 0),
      note_text_id: Application.get_env(:bezgelor_realm, :realm_note_text_id, 0)
    }

    {:ok, realm}
  end

  defp generate_session_key(account) do
    case Accounts.issue_session_key(account) do
      {:ok, session_key} -> {:ok, session_key}
      {:error, _} -> {:error, :database_error}
    end
  end

  defp build_realm_info(account, realm, session_key) do
    address_int = ip_to_uint32(realm.address)
    Logger.debug("[Realm] ServerRealmInfo: address=#{realm.address} (0x#{Integer.to_string(address_int, 16)}), port=#{realm.port}, account_id=#{account.id}, realm_name=#{realm.name}, type=#{inspect(realm.type)}")

    %ServerRealmInfo{
      address: address_int,
      port: realm.port,
      session_key: session_key,
      account_id: account.id,
      realm_name: realm.name,
      flags: realm.flags,
      type: realm.type,
      note_text_id: realm.note_text_id
    }
  end

  # Convert IP string to network byte order uint32
  defp ip_to_uint32(ip_string) when is_binary(ip_string) do
    [a, b, c, d] =
      ip_string
      |> String.split(".")
      |> Enum.map(&String.to_integer/1)

    <<n::big-unsigned-32>> = <<a, b, c, d>>
    n
  end

  defp build_denial(result, days \\ 0.0) do
    %ServerAuthDenied{
      result: result,
      error_value: 0,
      suspended_days: days
    }
  end

  defp denial_from_reason(:invalid_token), do: {:invalid_token, 0.0}
  defp denial_from_reason(:token_expired), do: {:invalid_token, 0.0}
  defp denial_from_reason(:version_mismatch), do: {:version_mismatch, 0.0}
  defp denial_from_reason(:account_banned), do: {:account_banned, 0.0}
  defp denial_from_reason({:account_suspended, days}), do: {:account_suspended, days / 1.0}
  defp denial_from_reason(:no_realms_available), do: {:no_realms_available, 0.0}
  defp denial_from_reason(:database_error), do: {:database_error, 0.0}
  defp denial_from_reason(_), do: {:unknown, 0.0}

  defp encode_packet(%ServerAuthDenied{} = packet) do
    writer = PacketWriter.new()
    {:ok, writer} = ServerAuthDenied.write(packet, writer)
    PacketWriter.to_binary(writer)
  end

  defp encode_packet(%ServerAuthAccepted{} = packet) do
    writer = PacketWriter.new()
    {:ok, writer} = ServerAuthAccepted.write(packet, writer)
    PacketWriter.to_binary(writer)
  end

  defp encode_packet(%ServerRealmMessages{} = packet) do
    writer = PacketWriter.new()
    {:ok, writer} = ServerRealmMessages.write(packet, writer)
    PacketWriter.to_binary(writer)
  end

  defp encode_packet(%ServerRealmInfo{} = packet) do
    writer = PacketWriter.new()
    {:ok, writer} = ServerRealmInfo.write(packet, writer)
    PacketWriter.to_binary(writer)
  end
end
