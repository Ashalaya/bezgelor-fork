defmodule BezgelorCrypto.PacketCrypt do
  @moduledoc """
  WildStar packet encryption/decryption.

  ## Overview

  This module implements WildStar's packet encryption scheme, which uses
  a 1024-bit key derived from either:

  - The client build number (for auth server)
  - A session key ticket (for world server)

  The encryption is a custom XOR-based cipher that maintains state
  between operations.

  ## Example

      # Create cipher for auth server
      key = BezgelorCrypto.PacketCrypt.key_from_auth_build()
      crypt = BezgelorCrypto.PacketCrypt.new(key)

      # Encrypt outgoing packet
      {:ok, encrypted} = BezgelorCrypto.PacketCrypt.encrypt(crypt, packet_data)

      # Decrypt incoming packet
      {:ok, decrypted} = BezgelorCrypto.PacketCrypt.decrypt(crypt, incoming_data)
  """

  @crypt_multiplier 0xAA7F8EA9
  @crypt_multiplier_2 0xAA7F8EAA
  @crypt_initial_value 0x718DA9074F2DEB91
  @mask64 0xFFFFFFFFFFFFFFFF

  # Default client build number and auth message - can be overridden via config
  @default_client_build 16042
  @default_auth_message 0x97998A0

  defstruct [:key, :key_value]

  @type t :: %__MODULE__{
          key: binary(),
          key_value: non_neg_integer()
        }

  @doc """
  Create a new packet cipher from a key integer.

  The key integer is used to derive a 1024-bit encryption key.
  """
  @spec new(non_neg_integer()) :: t()
  def new(key_integer) when is_integer(key_integer) do
    {key, key_value} = derive_key(key_integer)
    %__MODULE__{key: key, key_value: key_value}
  end

  @doc """
  Decrypt a packet buffer.

  Note: This creates a new state buffer for each operation. The cipher
  state is not modified between calls.

  Returns `{:ok, decrypted_binary}` on success, `{:error, reason}` on failure.
  """
  @spec decrypt(t(), binary()) :: {:ok, binary()} | {:error, atom()}
  def decrypt(%__MODULE__{key: key, key_value: key_value}, buffer) when is_binary(buffer) do
    if valid_key?(key) do
      {:ok, decrypt_blocks(buffer, key, start_v4(buffer), band(key_value, @mask64), <<>>)}
    else
      {:error, :invalid_key}
    end
  end

  def decrypt(_crypt, _buffer), do: {:error, :invalid_cipher}

  @doc """
  Encrypt a packet buffer.

  Returns `{:ok, encrypted_binary}` on success, `{:error, reason}` on failure.
  """
  @spec encrypt(t(), binary()) :: {:ok, binary()} | {:error, atom()}
  def encrypt(%__MODULE__{key: key, key_value: key_value}, buffer) when is_binary(buffer) do
    if valid_key?(key) do
      {:ok, encrypt_blocks(buffer, key, start_v4(buffer), band(key_value, @mask64), <<>>)}
    else
      {:error, :invalid_key}
    end
  end

  def encrypt(_crypt, _buffer), do: {:error, :invalid_cipher}

  @doc """
  Generate encryption key from client build and auth message.

  This is used for the auth server connection before session is established.
  The client build and auth message can be configured via:

      config :bezgelor_crypto,
        client_build: 16042,
        auth_message: 0x97998A0
  """
  @spec key_from_auth_build() :: non_neg_integer()
  def key_from_auth_build do
    client_build = Application.get_env(:bezgelor_crypto, :client_build, @default_client_build)
    auth_message = Application.get_env(:bezgelor_crypto, :auth_message, @default_auth_message)

    key = @crypt_initial_value + 0x5B88D61139619662
    key = band(key * @crypt_multiplier, 0xFFFFFFFFFFFFFFFF)
    key = band((key + client_build) * @crypt_multiplier, 0xFFFFFFFFFFFFFFFF)
    band((key + auth_message) * @crypt_multiplier, 0xFFFFFFFFFFFFFFFF)
  end

  @doc """
  Generate encryption key from a session key ticket.

  This is used for world server connections after authentication.
  The session key must be exactly 16 bytes.

  Returns the key integer directly for valid input. Raises ArgumentError
  for invalid session key length to fail fast on programming errors.
  """
  @spec key_from_ticket(binary()) :: non_neg_integer()
  def key_from_ticket(session_key) when is_binary(session_key) and byte_size(session_key) == 16 do
    key =
      session_key
      |> :binary.bin_to_list()
      |> Enum.reduce(@crypt_initial_value, fn byte, key ->
        band((key + byte) * @crypt_multiplier, 0xFFFFFFFFFFFFFFFF)
      end)

    band((key + key_from_auth_build()) * @crypt_multiplier, 0xFFFFFFFFFFFFFFFF)
  end

  def key_from_ticket(session_key) when is_binary(session_key) do
    raise ArgumentError,
          "session key must be exactly 16 bytes, got #{byte_size(session_key)} bytes"
  end

  # ============================================================================
  # Private Functions
  # ============================================================================

  # Exact port of C# key derivation loop
  defp derive_key(key_integer) do
    key_val = @crypt_initial_value
    v2 = band((key_val + key_integer) * @crypt_multiplier, 0xFFFFFFFFFFFFFFFF)

    {chunks, final_kv, _final_v2} =
      Enum.reduce(0..15, {[], key_val, v2}, fn _i, {acc, kv, v2} ->
        chunk = <<v2::little-64>>
        new_kv = band((kv + v2) * @crypt_multiplier, 0xFFFFFFFFFFFFFFFF)
        new_v2 = band((key_integer + v2) * @crypt_multiplier, 0xFFFFFFFFFFFFFFFF)
        {[chunk | acc], new_kv, new_v2}
      end)

    key = chunks |> Enum.reverse() |> IO.iodata_to_binary()
    {key, final_kv}
  end

  # The cipher works on the buffer in blocks of 8 bytes. The 8-byte state is XORed with the block
  # and with 8 bytes of the key, taken at `(v4 & 0xF) * 8` where `v4` counts up by one per block,
  # and it becomes the next block's state: the block's output when encrypting, its input when
  # decrypting (the original keeps the state reversed and indexes it from the end, which comes to
  # the same thing). A last block of fewer than 8 bytes uses the low bytes of the state and the key.
  # All of it is little-endian integers, so one XOR does the 8 bytes and no binary is rebuilt.
  defp encrypt_blocks(<<block::little-64, rest::binary>>, key, v4, state, acc) do
    out = bxor(bxor(block, state), key_block(key, v4))
    encrypt_blocks(rest, key, v4 + 1, out, <<acc::binary, out::little-64>>)
  end

  defp encrypt_blocks(<<>>, _key, _v4, _state, acc), do: acc

  defp encrypt_blocks(tail, key, v4, state, acc) do
    bits = bit_size(tail)
    <<block::little-size(bits)>> = tail
    mask = bsl(1, bits) - 1
    out = bxor(bxor(block, band(state, mask)), band(key_block(key, v4), mask))
    <<acc::binary, out::little-size(bits)>>
  end

  defp decrypt_blocks(<<block::little-64, rest::binary>>, key, v4, state, acc) do
    out = bxor(bxor(block, state), key_block(key, v4))
    decrypt_blocks(rest, key, v4 + 1, block, <<acc::binary, out::little-64>>)
  end

  defp decrypt_blocks(<<>>, _key, _v4, _state, acc), do: acc

  defp decrypt_blocks(tail, key, v4, state, acc) do
    bits = bit_size(tail)
    <<block::little-size(bits)>> = tail
    mask = bsl(1, bits) - 1
    out = bxor(bxor(block, band(state, mask)), band(key_block(key, v4), mask))
    <<acc::binary, out::little-size(bits)>>
  end

  # The block counter starts from the buffer's length.
  defp start_v4(buffer), do: band(@crypt_multiplier_2 * byte_size(buffer), 0xFFFFFFFF)

  # 8 bytes of the 128-byte key (16 blocks) for the block counter `v4`.
  defp key_block(key, v4) do
    offset = band(v4, 0xF) * 8
    <<_::binary-size(offset), block::little-64, _::binary>> = key
    block
  end

  defp valid_key?(key), do: is_binary(key) and byte_size(key) >= 128

  defp band(a, b), do: Bitwise.band(a, b)
  defp bxor(a, b), do: Bitwise.bxor(a, b)
  defp bsl(a, b), do: Bitwise.bsl(a, b)
end
