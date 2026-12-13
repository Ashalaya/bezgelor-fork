defmodule BezgelorCrypto.PacketCryptReference do
  @moduledoc """
  The byte-at-a-time PacketCrypt cipher as it was before the block rewrite, kept as the
  reference the equivalence property checks the fast version against. Slow on purpose: do
  not use it outside tests.
  """

  alias BezgelorCrypto.PacketCrypt

  @crypt_multiplier_2 0xAA7F8EAA

  @spec decrypt(PacketCrypt.t(), binary()) :: {:ok, binary()} | {:error, atom()}
  def decrypt(%PacketCrypt{key: key, key_value: key_value}, buffer) when is_binary(buffer) do
    length = byte_size(buffer)

    # Validate key is properly initialized
    if key == nil or byte_size(key) < 128 do
      {:error, :invalid_key}
    else
      # State initialized from key_value, reversed byte order for decrypt
      state = <<key_value::little-64>> |> reverse_bytes()

      v4 = band(@crypt_multiplier_2 * length, 0xFFFFFFFF)

      result =
        buffer
        |> :binary.bin_to_list()
        |> Enum.with_index()
        |> Enum.reduce_while({[], state, v4, 0}, fn {byte, i}, {acc, state, v4, v9} ->
          state_index = rem(i, 8)

          {v4, v9} =
            if state_index == 0 do
              {v4 + 1, band(v4, 0xF) * 8}
            else
              {v4, v9}
            end

          # Safely access bytes with bounds checking
          state_pos = 7 - state_index
          key_pos = v9 + state_index

          if state_pos < 0 or state_pos >= byte_size(state) or key_pos < 0 or
               key_pos >= byte_size(key) do
            {:halt, {:error, :index_out_of_bounds}}
          else
            state_byte = :binary.at(state, state_pos)
            key_byte = :binary.at(key, key_pos)

            output_byte = bxor(bxor(state_byte, byte), key_byte) |> band(0xFF)

            # Update state with input byte (decrypt)
            new_state = replace_byte(state, state_pos, byte)

            {:cont, {[output_byte | acc], new_state, v4, v9}}
          end
        end)

      case result do
        {:error, reason} ->
          {:error, reason}

        {output, _state, _v4, _v9} ->
          {:ok, output |> Enum.reverse() |> :binary.list_to_bin()}
      end
    end
  end

  def decrypt(_crypt, _buffer), do: {:error, :invalid_cipher}

  @doc """
  Encrypt a packet buffer.

  Returns `{:ok, encrypted_binary}` on success, `{:error, reason}` on failure.
  """
  @spec encrypt(PacketCrypt.t(), binary()) :: {:ok, binary()} | {:error, atom()}
  def encrypt(%PacketCrypt{key: key, key_value: key_value}, buffer) when is_binary(buffer) do
    length = byte_size(buffer)

    # Validate key is properly initialized
    if key == nil or byte_size(key) < 128 do
      {:error, :invalid_key}
    else
      # State initialized from key_value, normal byte order for encrypt
      state = <<key_value::little-64>>

      v4 = band(@crypt_multiplier_2 * length, 0xFFFFFFFF)

      result =
        buffer
        |> :binary.bin_to_list()
        |> Enum.with_index()
        |> Enum.reduce_while({[], state, v4, 0}, fn {byte, i}, {acc, state, v4, v9} ->
          state_index = rem(i, 8)

          {v4, v9} =
            if state_index == 0 do
              {v4 + 1, band(v4, 0xF) * 8}
            else
              {v4, v9}
            end

          # Safely access bytes with bounds checking
          key_pos = v9 + state_index

          if state_index < 0 or state_index >= byte_size(state) or key_pos < 0 or
               key_pos >= byte_size(key) do
            {:halt, {:error, :index_out_of_bounds}}
          else
            state_byte = :binary.at(state, state_index)
            key_byte = :binary.at(key, key_pos)

            output_byte = bxor(bxor(state_byte, byte), key_byte) |> band(0xFF)

            # Update state with output byte (encrypt)
            new_state = replace_byte(state, state_index, output_byte)

            {:cont, {[output_byte | acc], new_state, v4, v9}}
          end
        end)

      case result do
        {:error, reason} ->
          {:error, reason}

        {output, _state, _v4, _v9} ->
          {:ok, output |> Enum.reverse() |> :binary.list_to_bin()}
      end
    end
  end

  def encrypt(_crypt, _buffer), do: {:error, :invalid_cipher}

  defp reverse_bytes(<<bytes::binary-size(8)>>) do
    bytes |> :binary.bin_to_list() |> Enum.reverse() |> :binary.list_to_bin()
  end

  defp replace_byte(binary, index, new_byte) do
    <<prefix::binary-size(index), _old::8, suffix::binary>> = binary
    <<prefix::binary, new_byte::8, suffix::binary>>
  end

  defp band(a, b), do: Bitwise.band(a, b)
  defp bxor(a, b), do: Bitwise.bxor(a, b)
end
